extends SceneTree

# NM modifier codec checks (OVDR-18047 NM port spec 2026-12-17, P0):
#   1) v6 graph.modifiers.json type dispatch: NM records are never read as Kawaii chains
#   2) Non-Kawaii records round-trip verbatim; file order is kept
#   3) Optional `states`: 1..64 unique non-empty names that exist in graph.st.json; `[]` rejected;
#      written only when non-empty
#   4) NM.Protect v1 parameter ranges and defaults
#   5) weight = runsIn(state) ? alpha : 0, state rename propagation, delete guard
#   6) Flat kawaii_modifiers.json keeps typed records in passthrough
# Run: godot --headless --path <motion_studio> --script res://addons/motion_studio/tools/nm_modifiers_codec_test.gd

const Codec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const KAWAII_CODEC_PATH := "res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd"

var _failed := 0
var _passed := 0

func _initialize() -> void:
	run.call_deferred()

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("PASS: ", msg)
	else:
		_failed += 1
		printerr("FAIL: ", msg)

# Mirrors Samples/NMReactionPhysics as described in the 12-17 handoff: Balance in Idle,
# CoordinatedBalance and Protect in React, plus Kawaii chains with and without a scope.
func _st_doc() -> Dictionary:
	return {"states": {
		"a1": {"name": "Idle"},
		"b2": {"name": "React", "simulate": true, "entrySpeed": 120},
		"c3": {"name": "Recover"},
	}}

func _v6_doc() -> Dictionary:
	return JSON.parse_string(JSON.stringify({
		"id": "nm_reaction_physics",
		"kind": "Modifiers",
		"version": 6,
		"order": ["hair", "balance", "coord", "protect", "tail"],
		"modifiers": {
			"protect": {"type": "NM.Protect", "version": 1, "name": "Protect", "enabled": true, "alpha": 1.0,
				"rootBone": "UpperTorso02", "parameters": {"stiffness": 30, "damping": 2, "maxTorque": 15, "fallSpeed": 150},
				"states": ["React"]},
			"balance": {"type": "NM.Balance", "version": 1, "name": "Balance", "enabled": true, "alpha": 0.8,
				"rootBone": "LowerTorso", "parameters": {"supportRadius": 12, "pitch": 4, "maxCorrection": 20, "response": 6},
				"states": ["Idle"]},
			"coord": {"type": "NM.CoordinatedBalance", "version": 1, "name": "Coordinated", "enabled": true, "alpha": 1.0,
				"rootBone": "UpperTorso01", "parameters": {"stiffness": 35, "damping": 2, "maxTorque": 12, "prediction": 0.1, "legShare": 0.4, "ankleShare": 0.5},
				"states": ["React"]},
			"hair": {"name": "Hair", "enabled": true, "alpha": 1.0, "rootBone": "Hair01", "damping": 0.1, "stiffness": 0.05},
			"tail": {"name": "Tail", "enabled": true, "alpha": 0.5, "rootBone": "Tail01", "damping": 0.2, "stiffness": 0.1,
				"states": ["Idle", "Recover"]},
		},
	}))

func _with(doc: Dictionary, guid: String, patch: Dictionary) -> Dictionary:
	var d: Dictionary = doc.duplicate(true)
	for k in patch.keys():
		if patch[k] == null:
			d.modifiers[guid].erase(k)
		else:
			d.modifiers[guid][k] = patch[k]
	return d

func _with_params(doc: Dictionary, guid: String, patch: Dictionary) -> Dictionary:
	var d: Dictionary = doc.duplicate(true)
	for k in patch.keys():
		d.modifiers[guid].parameters[k] = patch[k]
	return d

func run() -> void:
	if ResourceLoader.exists(KAWAII_CODEC_PATH):
		var kc := load(KAWAII_CODEC_PATH)
		if kc != null and kc.has_method("register_with_core"):
			kc.register_with_core()
	var known := Codec.known_states_from_st(_st_doc())
	_check(known.size() == 3 and known.has("React") and not known.has("b2"), "state scope matches graph.st.json names, not ids")

	# 1) dispatch
	var doc := _v6_doc()
	var p := Codec.parse_document(doc, known)
	_check(p.ok, "NMReactionPhysics-style v6 document parses (%s)" % p.error)
	var k_ids := []
	for m in p.modifiers: k_ids.append(m.id)
	var t_ids := []
	for m in p.passthrough: t_ids.append(m.id)
	_check(k_ids == ["hair", "tail"], "only untyped records become Kawaii chains, in order (%s)" % str(k_ids))
	_check(t_ids == ["balance", "coord", "protect"], "NM records go to passthrough, in order (%s)" % str(t_ids))
	_check(p.order == ["hair", "balance", "coord", "protect", "tail"], "file order kept for every record")
	_check(p.modifiers[0].states.is_empty() and p.modifiers[1].states == ["Idle", "Recover"], "Kawaii scope read (none / Idle+Recover)")
	var protect: Dictionary = p.passthrough[2]
	_check(protect.type == "NM.Protect" and protect.states == ["React"] and protect.root_bone == "UpperTorso02", "Protect record typed, scoped to React")

	# 2) round trip
	var out := Codec.to_ue_v6_document(p.modifiers, p.id, p.passthrough, p.order)
	_check(out.order == doc.order, "write keeps evaluation order (%s)" % str(out.order))
	var same := true
	for guid in ["balance", "coord", "protect"]:
		same = same and out.modifiers[guid] == doc.modifiers[guid]
	_check(same, "NM records written back byte-for-byte equal (Dictionary ==)")
	_check(not out.modifiers.hair.has("states"), "no scope -> no `states` field written")
	_check(out.modifiers.tail.get("states", []) == ["Idle", "Recover"], "Kawaii scope written back")
	var p2 := Codec.parse_document(JSON.parse_string(JSON.stringify(out)), known)
	_check(p2.ok and p2.order == p.order and p2.passthrough.size() == 3 and p2.modifiers.size() == 2, "JSON text round trip re-parses identically")
	var unscoped := _with(doc, "protect", {"states": null})
	var pu := Codec.parse_document(unscoped, known)
	var ou := Codec.to_ue_v6_document(pu.modifiers, pu.id, pu.passthrough, pu.order)
	_check(pu.ok and not ou.modifiers.protect.has("states") and ou.modifiers.protect == unscoped.modifiers.protect, "unscoped NM record stays unscoped (field count unchanged)")

	# 3) states validation
	var bad_cases := {
		"empty array": _with(doc, "protect", {"states": []}),
		"unknown state": _with(doc, "protect", {"states": ["Ragdoll"]}),
		"duplicate state": _with(doc, "protect", {"states": ["React", "React"]}),
		"blank name": _with(doc, "protect", {"states": ["React", " "]}),
		"non-string": _with(doc, "protect", {"states": ["React", 3]}),
		"not an array": _with(doc, "protect", {"states": "React"}),
		"Kawaii unknown state": _with(doc, "hair", {"states": ["Nope"]}),
	}
	for label in bad_cases.keys():
		var r := Codec.parse_document(bad_cases[label], known)
		_check(not r.ok and r.error != "", "rejects states: %s (%s)" % [label, r.error])
	var many := []
	for i in 65: many.append("S%d" % i)
	_check(not Codec.parse_states(many).ok, "rejects more than 64 states")
	many.resize(64)
	_check(Codec.parse_states(many).ok, "accepts 64 states")
	_check(Codec.parse_document(_with(doc, "protect", {"states": ["Ragdoll"]})).ok, "without graph.st.json, membership is not checked")

	# 4) Protect schema
	_check(not Codec.parse_document(_with_params(doc, "protect", {"fallSpeed": 2500}), known).ok, "rejects Protect fallSpeed 2500 (max 2000)")
	_check(not Codec.parse_document(_with_params(doc, "protect", {"stiffness": -1}), known).ok, "rejects Protect stiffness -1")
	_check(not Codec.parse_document(_with_params(doc, "protect", {"bogus": 1}), known).ok, "rejects unknown Protect parameter")
	_check(not Codec.parse_document(_with_params(doc, "protect", {"damping": "2"}), known).ok, "rejects non-numeric Protect parameter")
	_check(not Codec.parse_document(_with(doc, "protect", {"version": 2}), known).ok, "rejects Protect version 2")
	_check(not Codec.parse_document(_with(doc, "protect", {"parameters": [1, 2]}), known).ok, "rejects non-object parameters")
	var bare := Codec.parse_document(_with(doc, "protect", {"parameters": null, "rootBone": null}), known)
	var bp: Dictionary = bare.passthrough[2]
	_check(bare.ok and bp.parameters == {"stiffness": 30.0, "damping": 2.0, "maxTorque": 15.0, "fallSpeed": 150.0} and bp.root_bone == "UpperTorso02", "Protect defaults fill missing parameters and rootBone")
	_check(not bare.passthrough[2].raw.has("parameters"), "defaults are not written into the raw record")
	var future := Codec.parse_document(_with(doc, "coord", {"type": "NM.Future", "version": 9}), known)
	_check(future.ok and future.passthrough[1].type == "NM.Future", "unknown future type passes through unvalidated")

	# 5) runtime weight, rename, delete guard
	_check(Codec.modifier_weight(protect, "React") == 1.0 and Codec.modifier_weight(protect, "Idle") == 0.0, "Protect weight: React=alpha, Idle=0")
	_check(is_equal_approx(Codec.modifier_weight(p.modifiers[1], "Recover"), 0.5) and Codec.modifier_weight(p.modifiers[1], "React") == 0.0, "Kawaii scoped weight follows alpha in scope, 0 outside")
	_check(Codec.modifier_weight(p.modifiers[0], "React") == 1.0, "unscoped modifier runs in every state")
	var off := protect.duplicate(true)
	off.enabled = false
	_check(Codec.modifier_weight(off, "React") == 0.0, "disabled modifier weight is 0")
	var ren := doc.duplicate(true)
	_check(Codec.modifiers_using_state(ren, "React") == ["protect", "coord"] or Codec.modifiers_using_state(ren, "React") == ["coord", "protect"], "delete guard lists React users")
	_check(Codec.modifiers_using_state(ren, "Recover") == ["tail"], "delete guard lists Recover users")
	_check(Codec.rename_state_in_document(ren, "React", "Hit") == 2, "rename touches both React references")
	var known2 := known.duplicate()
	known2.erase("React")
	known2["Hit"] = true
	var pr := Codec.parse_document(ren, known2)
	_check(pr.ok and pr.passthrough[2].states == ["Hit"] and Codec.modifiers_using_state(ren, "React").is_empty(), "renamed document is valid against the renamed state machine")

	# 6) flat format
	var flat: Dictionary = JSON.parse_string(JSON.stringify({"schemaVersion": 6, "modifiers": [
		{"id": "hair", "type": "KawaiiPhysics", "name": "Hair", "rootBone": "Hair01", "states": ["Idle"]},
		{"id": "protect", "type": "NM.Protect", "version": 1, "name": "Protect", "parameters": {"fallSpeed": 300}, "states": ["React"]},
	]}))
	var pf := Codec.parse_document(flat, known)
	_check(pf.ok and pf.modifiers.size() == 1 and pf.modifiers[0].states == ["Idle"] and pf.passthrough.size() == 1 and pf.passthrough[0].parameters.fallSpeed == 300.0, "flat file: Kawaii scoped, Protect kept in passthrough")

	print("NM_CODEC_TEST passed=%d failed=%d" % [_passed, _failed])
	if _failed == 0:
		print("ALL_NM_MODIFIERS_CODEC_PASS")
	quit(1 if _failed > 0 else 0)
