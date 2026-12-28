@tool
class_name MotionModifiersCodec
extends RefCounted

# Core v6 modifier document codec & UE <-> Godot coordinate conversion utilities.
# Supports:
# 1) UE MotionStudio v6 `graph.modifiers.json` (`kind: "Modifiers"`, `version: 6`, `order[]`, `modifiers{guid: ...}`)
# 2) Flat `kawaii_modifiers.json` (`schemaVersion: 6`, `modifiers[]`)
# 3) Embedded GLB `kawaiiPhysicsChains` extras
#
# Type dispatch delegates known modifier types (e.g. "KawaiiPhysics", "EzCloth.*", etc.) to
# handlers registered in MotionExtensionRegistry. Any record whose type has no registered
# handler is preserved verbatim in `passthrough` so load/save round trips are lossless.

const ExtRegistry := preload("motion_extension_registry.gd")

const V6_VERSION := 6
const UE_CM_TO_M := 0.01
const M_TO_UE_CM := 100.0
const GLB_MAGIC := 0x46546C67 # "glTF"
const GLB_JSON_CHUNK := 0x4E4F534A # "JSON"

const KAWAII_TYPE := "KawaiiPhysics"
const MAX_STATES := 64

# Parameter schemas validated directly by the Core codec. Values stay in UE units in the file;
# runtime conversion happens where the modifier implementation is constructed.
const NM_SCHEMAS := {
	"NM.Protect": {
		"version": 1,
		"rootBone": "UpperTorso02",
		"parameters": {
			"stiffness": {"default": 30.0, "min": 0.0, "max": 200.0},
			"damping": {"default": 2.0, "min": 0.0, "max": 20.0},
			"maxTorque": {"default": 15.0, "min": 0.0, "max": 60.0},
			"fallSpeed": {"default": 150.0, "min": 0.0, "max": 2000.0},
		},
	},
	"NM.PoweredDrive": {
		"version": 1,
		"rootBone": "Pelvis",
		"parameters": {
			"stiffness": {"default": 24.0, "min": 0.0, "max": 200.0},
			"damping": {"default": 3.0, "min": 0.0, "max": 20.0},
			"maxTorque": {"default": 40.0, "min": 0.0, "max": 120.0},
			"gravityComp": {"default": 1.0, "min": 0.0, "max": 1.0},
		},
	},
	"NM.ActiveBalance": {
		"version": 1,
		"rootBone": "Pelvis",
		"parameters": {
			"stiffness": {"default": 58.0, "min": 0.0, "max": 250.0},
			"damping": {"default": 6.5, "min": 0.0, "max": 30.0},
			"maxTorque": {"default": 70.0, "min": 0.0, "max": 180.0},
			"uprightTorque": {"default": 110.0, "min": 0.0, "max": 260.0},
			"supportStiffness": {"default": 760.0, "min": 0.0, "max": 2500.0},
			"supportDamping": {"default": 92.0, "min": 0.0, "max": 400.0},
			"footDrag": {"default": 2.4, "min": 0.0, "max": 20.0},
			"gravityComp": {"default": 0.78, "min": 0.0, "max": 1.0},
		},
	},
}

static func is_kawaii_type(t: Variant) -> bool:
	var s := str(t) if t != null else ""
	return s == "" or s == KAWAII_TYPE

static func canonical_type(raw_type: Variant) -> String:
	return KAWAII_TYPE if is_kawaii_type(raw_type) else str(raw_type)

static func parse_states(raw: Variant, known_states: Dictionary = {}) -> Dictionary:
	if raw == null:
		return {"ok": true, "states": [] as Array[String], "error": ""}
	if not (raw is Array):
		return {"ok": false, "states": [] as Array[String], "error": "states must be an array"}
	if raw.is_empty():
		return {"ok": false, "states": [] as Array[String], "error": "states must not be empty"}
	if raw.size() > MAX_STATES:
		return {"ok": false, "states": [] as Array[String], "error": "states exceeds %d entries" % MAX_STATES}
	var out: Array[String] = []
	var seen := {}
	for item in raw:
		if not (item is String):
			return {"ok": false, "states": [] as Array[String], "error": "state name must be a string"}
		var s := str(item)
		if s.strip_edges() == "":
			return {"ok": false, "states": [] as Array[String], "error": "state name must not be empty"}
		if seen.has(s):
			return {"ok": false, "states": [] as Array[String], "error": "duplicate state '%s'" % s}
		if not known_states.is_empty() and not known_states.has(s):
			return {"ok": false, "states": [] as Array[String], "error": "unknown state '%s'" % s}
		seen[s] = true
		out.append(s)
	return {"ok": true, "states": out, "error": ""}

## State names of a graph.st.json document (states are keyed by id, matched by `name`).
static func known_states_from_st(st_doc: Dictionary) -> Dictionary:
	var out := {}
	var states = st_doc.get("states", {})
	if states is Dictionary:
		for sid in states.keys():
			var s = states[sid]
			out[str(s.get("name", sid)) if s is Dictionary else str(sid)] = true
	return out

## True when a modifier with this scope runs in `state` (empty scope = every state).
static func runs_in(states: Array, state: String) -> bool:
	return states.is_empty() or states.has(state)

## Spec section 2: weight = runsIn(currentState) ? alpha : 0.
static func modifier_weight(entry: Dictionary, state: String) -> float:
	if not bool(entry.get("enabled", true)):
		return 0.0
	var states: Array = entry.get("states", []) if entry.get("states") is Array else []
	return clampf(float(entry.get("alpha", 1.0)), 0.0, 1.0) if runs_in(states, state) else 0.0

static func validate_typed_record(guid: String, raw: Dictionary) -> Array[String]:
	var errs: Array[String] = []
	var t := str(raw.get("type", ""))
	var label := "%s (%s)" % [str(raw.get("name", guid)), t]
	if raw.has("parameters") and not (raw.get("parameters") is Dictionary):
		errs.append("%s: parameters must be an object" % label)
		return errs
	var schema: Dictionary = NM_SCHEMAS.get(t, {})
	if schema.is_empty():
		return errs
	if raw.has("version") and int(raw.get("version")) != int(schema.version):
		errs.append("%s: unsupported version %s (expected %d)" % [label, str(raw.get("version")), int(schema.version)])
	var params: Dictionary = raw.get("parameters", {})
	var defs: Dictionary = schema.parameters
	for key in params.keys():
		if not defs.has(key):
			errs.append("%s: unknown parameter '%s'" % [label, key])
			continue
		var v = params[key]
		if not (v is float or v is int):
			errs.append("%s: parameter '%s' must be a number" % [label, key])
			continue
		var d: Dictionary = defs[key]
		if float(v) < float(d.min) or float(v) > float(d.max):
			errs.append("%s: %s=%s is outside %s..%s" % [label, key, str(v), str(d.min), str(d.max)])
	return errs

static func typed_parameters(raw: Dictionary) -> Dictionary:
	var out := {}
	var schema: Dictionary = NM_SCHEMAS.get(str(raw.get("type", "")), {})
	if not schema.is_empty():
		for key in schema.parameters.keys():
			out[key] = float(schema.parameters[key].default)
	var params = raw.get("parameters", {})
	if params is Dictionary:
		for key in params.keys():
			out[key] = params[key]
	return out

static func _passthrough_entry(guid: String, raw: Dictionary, states: Array[String]) -> Dictionary:
	var t := canonical_type(raw.get("type", ""))
	var schema: Dictionary = NM_SCHEMAS.get(t, {})
	return {
		"id": guid,
		"type": str(raw.get("type", "")),
		"version": int(raw.get("version", 0)),
		"name": str(raw.get("name", guid)),
		"enabled": bool(raw.get("enabled", true)),
		"alpha": clampf(float(raw.get("alpha", 1.0)), 0.0, 1.0),
		"root_bone": str(raw.get("rootBone", raw.get("root_bone", schema.get("rootBone", "")))),
		"states": states,
		"parameters": typed_parameters(raw),
		"raw": raw.duplicate(true),
	}

static func rename_state_in_document(doc: Dictionary, old_name: String, new_name: String) -> int:
	var changed := 0
	for rec in _raw_records(doc):
		var states = rec.get("states")
		if states is Array:
			for i in states.size():
				if str(states[i]) == old_name:
					states[i] = new_name
					changed += 1
	return changed

static func modifiers_using_state(doc: Dictionary, state_name: String) -> Array[String]:
	var out: Array[String] = []
	var mods = doc.get("modifiers")
	if mods is Dictionary:
		for guid in mods.keys():
			var rec = mods[guid]
			if rec is Dictionary and rec.get("states") is Array and rec.states.has(state_name):
				out.append(str(guid))
	elif mods is Array:
		for i in mods.size():
			var rec = mods[i]
			if rec is Dictionary and rec.get("states") is Array and rec.states.has(state_name):
				out.append(str(rec.get("id", i)))
	return out

static func _raw_records(doc: Dictionary) -> Array:
	var out := []
	var mods = doc.get("modifiers")
	if mods is Dictionary:
		for guid in mods.keys():
			if mods[guid] is Dictionary:
				out.append(mods[guid])
	elif mods is Array:
		for rec in mods:
			if rec is Dictionary:
				out.append(rec)
	return out

# UE Z-up (X_fwd, Y_right, Z_up) <-> Godot Y-up (X, Z, -Y) orthonormal conjugation basis M (det = +1)
static func ue_to_godot_basis_matrix() -> Basis:
	return Basis(
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 1.0, 0.0)
	)

static func ue_vec_cm_to_godot_m(v: Variant) -> Vector3:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	if v is Dictionary:
		x = float(v.get("x", v.get("X", 0.0)))
		y = float(v.get("y", v.get("Y", 0.0)))
		z = float(v.get("z", v.get("Z", 0.0)))
	elif v is Array and v.size() >= 3:
		x = float(v[0])
		y = float(v[1])
		z = float(v[2])
	elif v is Vector3:
		x = v.x
		y = v.y
		z = v.z
	return Vector3(x, z, -y) * UE_CM_TO_M

static func godot_m_to_ue_vec_cm(v: Vector3) -> Dictionary:
	return {
		"x": v.x * M_TO_UE_CM,
		"y": -v.z * M_TO_UE_CM,
		"z": v.y * M_TO_UE_CM,
	}

static func ue_extent_cm_to_godot_m(v: Variant) -> Vector3:
	var x := 5.0
	var y := 5.0
	var z := 5.0
	if v is Dictionary:
		x = absf(float(v.get("x", v.get("X", 5.0))))
		y = absf(float(v.get("y", v.get("Y", 5.0))))
		z = absf(float(v.get("z", v.get("Z", 5.0))))
	elif v is Array and v.size() >= 3:
		x = absf(float(v[0]))
		y = absf(float(v[1]))
		z = absf(float(v[2]))
	elif v is Vector3:
		x = absf(v.x)
		y = absf(v.y)
		z = absf(v.z)
	return Vector3(x, z, y) * UE_CM_TO_M

static func godot_extent_m_to_ue_cm(v: Vector3) -> Dictionary:
	return {
		"x": absf(v.x) * M_TO_UE_CM,
		"y": absf(v.z) * M_TO_UE_CM,
		"z": absf(v.y) * M_TO_UE_CM,
	}

static func ue_vec_cm_to_ue_m(v: Variant) -> Vector3:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	if v is Dictionary:
		x = float(v.get("x", v.get("X", 0.0)))
		y = float(v.get("y", v.get("Y", 0.0)))
		z = float(v.get("z", v.get("Z", 0.0)))
	elif v is Array and v.size() >= 3:
		x = float(v[0])
		y = float(v[1])
		z = float(v[2])
	elif v is Vector3:
		x = v.x
		y = v.y
		z = v.z
	return Vector3(x, y, z) * UE_CM_TO_M

static func ue_extent_cm_to_ue_m(v: Variant) -> Vector3:
	var x := 5.0
	var y := 5.0
	var z := 5.0
	if v is Dictionary:
		x = absf(float(v.get("x", v.get("X", 5.0))))
		y = absf(float(v.get("y", v.get("Y", 5.0))))
		z = absf(float(v.get("z", v.get("Z", 5.0))))
	elif v is Array and v.size() >= 3:
		x = absf(float(v[0]))
		y = absf(float(v[1]))
		z = absf(float(v[2]))
	elif v is Vector3:
		x = absf(v.x)
		y = absf(v.y)
		z = absf(v.z)
	return Vector3(x, y, z) * UE_CM_TO_M

static func ue_fbx_vec_cm_to_godot_m(v: Variant) -> Vector3:
	var ue_m := ue_vec_cm_to_ue_m(v)
	return Vector3(ue_m.x, ue_m.z, ue_m.y)

static func ue_rotator_deg_to_ue_quat(rot: Variant) -> Quaternion:
	var pitch_deg := 0.0
	var yaw_deg := 0.0
	var roll_deg := 0.0
	if rot is Dictionary:
		pitch_deg = float(rot.get("pitch", rot.get("Pitch", 0.0)))
		yaw_deg = float(rot.get("yaw", rot.get("Yaw", 0.0)))
		roll_deg = float(rot.get("roll", rot.get("Roll", 0.0)))
	elif rot is Vector3:
		pitch_deg = rot.x
		yaw_deg = rot.y
		roll_deg = rot.z
	if is_zero_approx(pitch_deg) and is_zero_approx(yaw_deg) and is_zero_approx(roll_deg):
		return Quaternion.IDENTITY
	var half_p := deg_to_rad(pitch_deg) * 0.5
	var half_y := deg_to_rad(yaw_deg) * 0.5
	var half_r := deg_to_rad(roll_deg) * 0.5
	var sp := sin(half_p)
	var cp := cos(half_p)
	var sy := sin(half_y)
	var cy := cos(half_y)
	var sr := sin(half_r)
	var cr := cos(half_r)
	return Quaternion(
		cr * sp * sy - sr * cp * cy,
		-cr * sp * cy - sr * cp * sy,
		cr * cp * sy - sr * sp * cy,
		cr * cp * cy + sr * sp * sy
	).normalized()

static func ue_rotator_deg_to_godot_quat(rot: Variant) -> Quaternion:
	var pitch_deg := 0.0
	var yaw_deg := 0.0
	var roll_deg := 0.0
	if rot is Dictionary:
		pitch_deg = float(rot.get("pitch", rot.get("Pitch", 0.0)))
		yaw_deg = float(rot.get("yaw", rot.get("Yaw", 0.0)))
		roll_deg = float(rot.get("roll", rot.get("Roll", 0.0)))
	elif rot is Vector3:
		pitch_deg = rot.x
		yaw_deg = rot.y
		roll_deg = rot.z
	if is_zero_approx(pitch_deg) and is_zero_approx(yaw_deg) and is_zero_approx(roll_deg):
		return Quaternion.IDENTITY
	var b_ue := (
		Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(yaw_deg))
		* Basis(Vector3(0.0, 1.0, 0.0), deg_to_rad(-pitch_deg))
		* Basis(Vector3(1.0, 0.0, 0.0), deg_to_rad(roll_deg))
	)
	var m := ue_to_godot_basis_matrix()
	var b_gd := m * b_ue * m.transposed()
	return b_gd.orthonormalized().get_rotation_quaternion()

static func parse_document(doc: Dictionary, known_states: Dictionary = {}) -> Dictionary:
	var result := {
		"ok": false,
		"format": "",
		"version": 0,
		"id": str(doc.get("id", "")),
		"modifiers": [] as Array[Dictionary],
		"passthrough": [] as Array[Dictionary],
		"order": [] as Array[String],
		"errors": [] as Array[String],
		"error": "",
	}
	var entries: Array = [] # [guid, raw]
	if doc.has("order") and not doc.order is Array:
		result.error = "Expected an array of modifier IDs"
		return result
	for key in ["version", "schemaVersion"]:
		if doc.has(key) and not (doc[key] is int or doc[key] is float):
			result.error = "Invalid " + key
			return result

	if str(doc.get("kind", "")) == "Modifiers" and doc.get("modifiers") is Dictionary:
		var ver := int(doc.get("version", 0))
		if ver != V6_VERSION:
			result.error = "Unsupported Modifiers document version: %d (expected %d)" % [ver, V6_VERSION]
			return result
		var mod_map: Dictionary = doc.get("modifiers", {})
		var seen := {}
		var order_arr = doc.get("order", [])
		if order_arr is Array:
			for raw_id in order_arr:
				var gid := str(raw_id)
				if mod_map.has(gid) and mod_map[gid] is Dictionary and not seen.has(gid):
					seen[gid] = true
					entries.append([gid, mod_map[gid]])
		for raw_key in mod_map.keys():
			var gid := str(raw_key)
			if mod_map[raw_key] is Dictionary and not seen.has(gid):
				seen[gid] = true
				entries.append([gid, mod_map[raw_key]])
		result.format = "ue_graph_modifiers_v6"
		result.version = ver
	elif doc.get("modifiers") is Array:
		var ver := int(doc.get("schemaVersion", doc.get("version", V6_VERSION)))
		var arr: Array = doc.get("modifiers", [])
		for i in arr.size():
			var entry = arr[i]
			if entry is Dictionary:
				entries.append([str(entry.get("id", "mod_%03d_%s" % [i, str(entry.get("name", "chain"))])), entry])
		result.format = "kawaii_modifiers_v6"
		result.version = ver
	elif doc.get("kawaiiPhysicsChains") is Array:
		result.format = "glb_extras_kawaii_chains"
		result.version = V6_VERSION
		for i in doc.kawaiiPhysicsChains.size():
			var entry = doc.kawaiiPhysicsChains[i]
			if entry is Dictionary:
				entries.append([str(entry.get("chainId", "glb_chain_%03d" % i)), entry])

	if result.format != "":
		var errors: Array[String] = []
		var records = doc.get("modifiers", doc.get("kawaiiPhysicsChains", []))
		if records is Array and entries.size() != records.size():
			errors.append("Expected modifier objects")
		elif records is Dictionary and entries.size() != records.size():
			errors.append("Expected modifier objects")
		for pair in entries:
			var guid: String = pair[0]
			var raw: Dictionary = pair[1]
			if guid.is_empty() or result.order.has(guid):
				errors.append("Missing or duplicate modifier ID: " + guid)
				continue
			var st := parse_states(raw.get("states", null), known_states)
			if not st.ok:
				errors.append("%s: %s" % [str(raw.get("name", guid)), st.error])
			result.order.append(guid)
			var ctype := canonical_type(raw.get("type", null))
			var handler := ExtRegistry.get_codec_handler(ctype)
			if not handler.is_empty() and handler.has("normalize"):
				if handler.has("validate"):
					var val_fn: Callable = handler["validate"]
					if val_fn.is_valid():
						var issue = val_fn.call(raw)
						if issue is String and not issue.is_empty():
							errors.append(guid + ": " + issue)
							continue
						elif issue is Array and not issue.is_empty():
							for e in issue:
								errors.append(str(e))
							continue
				var norm_fn: Callable = handler["normalize"]
				if norm_fn.is_valid():
					result.modifiers.append(norm_fn.call(guid, raw, st.states))
					continue
			# Unregistered extension type (or NM.* typed record): validate known NM schema and keep verbatim.
			if not is_kawaii_type(raw.get("type", null)):
				errors.append_array(validate_typed_record(guid, raw))
			result.passthrough.append(_passthrough_entry(guid, raw, st.states))
		result.errors = errors
		result.ok = errors.is_empty()
		if not errors.is_empty():
			result.error = "; ".join(errors)
		return result

	result.error = "Unrecognized modifier JSON format"
	return result

static func load_json_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "File not found: " + path, "modifiers": []}
	var text := FileAccess.get_file_as_string(path)
	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		return {"ok": false, "error": "Invalid JSON: " + path, "modifiers": []}
	return parse_document(parser.data)

static func to_ue_v6_document(modifiers: Array, doc_id: String = "", passthrough: Array = [], order: Array = []) -> Dictionary:
	var mods_map := {}
	var built_order: Array[String] = []
	for i in modifiers.size():
		var m: Dictionary = modifiers[i]
		var guid := str(m.get("id", "mod_%03d" % i))
		built_order.append(guid)
		var ctype := canonical_type(m.get("type", KAWAII_TYPE))
		var handler := ExtRegistry.get_codec_handler(ctype)
		if not handler.is_empty() and handler.has("serialize"):
			var ser_fn: Callable = handler["serialize"]
			if ser_fn.is_valid():
				mods_map[guid] = ser_fn.call(m)
				continue
		if m.get("raw") is Dictionary:
			mods_map[guid] = m.raw.duplicate(true)
	for p in passthrough:
		if p is Dictionary and p.has("id") and p.get("raw") is Dictionary:
			var pguid := str(p.id)
			if not mods_map.has(pguid):
				mods_map[pguid] = p.raw.duplicate(true)
				built_order.append(pguid)
	var final_order: Array[String] = []
	var placed := {}
	for raw_id in order:
		var oid := str(raw_id)
		if mods_map.has(oid) and not placed.has(oid):
			placed[oid] = true
			final_order.append(oid)
	for oid in built_order:
		if mods_map.has(oid) and not placed.has(oid):
			placed[oid] = true
			final_order.append(oid)
	return {
		"id": doc_id,
		"kind": "Modifiers",
		"version": V6_VERSION,
		"order": final_order,
		"modifiers": mods_map,
	}

static func extract_glb_json(glb_path: String) -> Dictionary:
	if not FileAccess.file_exists(glb_path):
		return {}
	var f := FileAccess.open(glb_path, FileAccess.READ)
	if not f:
		return {}
	var bytes := f.get_buffer(f.get_length())
	f.close()
	if bytes.size() < 20:
		return {}
	var magic := bytes.decode_u32(0)
	if magic != GLB_MAGIC or bytes.decode_u32(4) != 2:
		return {}
	var chunk_len := int(bytes.decode_u32(12))
	var chunk_type := bytes.decode_u32(16)
	if chunk_type != GLB_JSON_CHUNK or 20 + chunk_len > bytes.size():
		return {}
	var json_text := bytes.slice(20, 20 + chunk_len).get_string_from_utf8()
	var parsed = JSON.parse_string(json_text)
	return parsed if parsed is Dictionary else {}
