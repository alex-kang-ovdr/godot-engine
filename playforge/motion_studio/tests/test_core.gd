extends SceneTree

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Journal = preload("res://addons/playforge_motion/core/motion_journal.gd")
var checks = 0
var failures = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("FAIL: " + label)
	else: print("PASS: " + label)

func _initialize() -> void:
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	check(Model.validate_document(doc).is_empty(), "Original web v4 document validation")
	var original = doc.duplicate(true)
	var edit = {"op": "asset_set_key", "clip_id": "clip:walk", "bone_id": "UpperLeg_L", "property": "rotation", "axis": "x", "frame": 15, "value": 12}
	var result = Model.preview_commands(doc, [edit, {"op": "set_parameters", "values": {"speed": 3.4}}])
	check(result.ok and result.document.defaultParameters.speed == 3.4, "Mixed asset/network transaction")
	check(doc == original, "Preview never changes input document")
	var track = Model.channel(result.document.animationLibrary.clips["clip:walk"], "UpperLeg_L", "rotation", "x")
	check(track["keys"].size() == 5 and track["keys"][1].id == "key_15" and track["keys"][1].value == 12, "Same-frame edit preserves key ID and count")
	var moved = Model.preview_commands(result.document, [{"op": "asset_move_key", "clip_id": "clip:walk", "track_id": track.id, "key_id": "key_15", "frame": 20, "value": 16}])
	var moved_track = Model.channel(moved.document.animationLibrary.clips["clip:walk"], "UpperLeg_L", "rotation", "x")
	check(moved.ok and Model.entity(moved_track["keys"], "key_15").frame == 20, "Key move preserves stable ID")
	var bad = Model.preview_commands(moved.document, [{"op": "asset_move_key", "clip_id": "clip:walk", "track_id": track.id, "key_id": "key_15", "frame": 30}])
	check(not bad.ok, "Occupied key frame rejected")
	bad = Model.preview_commands(doc, [edit, {"op": "asset_set_settings", "clip_id": "clip:walk", "values": {"fps": 0}}])
	check(not bad.ok and doc == original, "Invalid second command rejects entire batch")
	bad = Model.preview_commands(doc, [{"op": "asset_set_key", "clip_id": "clip:walk", "bone_id": "Unknown", "property": "rotation", "axis": "x", "frame": 0, "value": 1}])
	check(not bad.ok, "Unknown bone rejected")
	bad = Model.preview_commands(doc, [{"op": "set_physics", "values": {"balance": "yes"}}])
	check(not bad.ok, "Typed boolean validation")
	bad = Model.preview_commands(doc, [{"op": "move_node", "node_id": "walk", "x": 10, "y": 20, "surprise": true}])
	check(not bad.ok, "Unknown command field rejected")
	var step = {"keys": [{"frame": 0, "value": 4, "interpolation": "step", "inTangent": 0, "outTangent": 0}, {"frame": 10, "value": 9, "interpolation": "linear", "inTangent": 0, "outTangent": 0}]}
	check(Model.sample_track(step, 9.99) == 4 and Model.sample_track(step, 10) == 9, "Step interpolation exact key boundary")
	var trimmed = Model.preview_commands(doc, [{"op": "asset_trim_clip", "clip_id": "clip:walk", "start": 6, "end": 54}])
	if not trimmed.ok:
		print(trimmed)
		quit(1)
		return
	check(trimmed.ok and trimmed.document.animationLibrary.clips["clip:walk"].durationFrames == 48, "Trim rebases clip range")
	var trim_track = Model.channel(trimmed.document.animationLibrary.clips["clip:walk"], "UpperLeg_L", "rotation", "x")
	var base_track = Model.channel(doc.animationLibrary.clips["clip:walk"], "UpperLeg_L", "rotation", "x")
	var error = 0.0
	for frame in range(97): error = maxf(error, absf(Model.sample_track(trim_track, frame * 0.5) - Model.sample_track(base_track, 6 + frame * 0.5)))
	check(error < 0.00001, "Cubic Trim retains boundary values and derivatives")
	var baked = Model.preview_commands(doc, [{"op": "asset_bake_clip", "clip_id": "clip:walk", "step": 1}])
	var bake_track = Model.channel(baked.document.animationLibrary.clips["clip:walk"], "UpperLeg_L", "rotation", "x")
	error = 0.0
	for frame in range(61): error = maxf(error, absf(Model.sample_track(bake_track, frame) - Model.sample_track(base_track, frame)))
	check(baked.ok and bake_track["keys"].size() == 61 and error < 0.00001, "Bake preserves integer-frame samples")
	var sampled = Model.sample_pose(doc, "clip:walk", 15)
	check(sampled.ok and sampled.world.size() == 17 and absf(sampled.world["Chest"].origin.y - 1.465) < 0.00001, "Native FK hierarchy computes 17-bone pose")
	check(absf(sampled.root_delta.z - 0.4) < 0.00001 and absf(sampled.world["Root"].origin.z) < 0.00001, "Root motion delta separated from in-place preview")
	var raw = Model.sample_pose(doc, "clip:walk", 15, true)
	check(absf(raw.world["Root"].origin.z - 0.4) < 0.00001, "Raw pose preserves source root translation")
	var rotated = Model.local_transform({"translation": [0, 0, 0], "rotation": [30, 40, 50], "scale": [1, 1, 1]})
	check((rotated.basis * Vector3.RIGHT).distance_to(Vector3(0.4924038765, 0.5868240888, -0.6427876097)) < 0.00001, "XYZ canonical rotation is explicit RzRyRx")
	var fps_change = Model.preview_commands(doc, [{"op": "asset_set_settings", "clip_id": "clip:walk", "values": {"fps": 60}}])
	check(fps_change.ok and fps_change.document.animationLibrary.clips["clip:walk"].durationFrames == 60 and Model.sample_pose(fps_change.document, "clip:walk", 60).seconds == 1, "FPS policy preserves frame indices")
	var created = Model.preview_commands(doc, [{"op": "asset_create_clip", "clip_id": "clip:test", "name": "Reach", "skeleton_id": "rig:forge_biped", "fps": 30, "duration_frames": 45}, {"op": "asset_bind_network", "clip_id": "clip:test", "node_id": "walk"}, {"op": "asset_rename_clip", "clip_id": "clip:test", "name": "Reach Revised"}])
	check(created.ok and Model.entity(created.document.nodes, "walk").clip == "Reach Revised", "Create, stable binding and rename share transaction")
	bad = Model.preview_commands(doc, [{"op": "disconnect_nodes", "edge_id": "e1"}, {"op": "connect_nodes", "edge_id": "bad", "from": "speed", "to": "locomotion", "port": "a"}])
	check(not bad.ok, "Graph rejects Float-to-Pose connection")
	bad = Model.preview_commands(doc, [{"op": "connect_nodes", "edge_id": "bad", "from": "idle", "to": "locomotion", "port": "b"}])
	check(not bad.ok, "Graph rejects occupied input")
	bad = Model.preview_commands(doc, [{"op": "disconnect_nodes", "edge_id": "e1"}, {"op": "connect_nodes", "edge_id": "bad", "from": "footik", "to": "locomotion", "port": "a"}])
	check(not bad.ok, "Graph rejects cycle")
	var journal = Journal.new(); check(journal.configure(doc).ok, "Configure journal")
	var applied = journal.apply_commands([edit, {"op": "set_parameters", "values": {"speed": 3.4}}], "Mixed edit", "agent", 0, "request-1")
	check(applied.ok and journal.entries.size() == 2 and journal.revision == 1, "One batch creates one journal commit")
	check(journal.undo().ok and journal.document == doc and journal.revision == 2, "Shared Undo restores entire transaction")
	check(journal.redo().ok and journal.document.defaultParameters.speed == 3.4 and journal.revision == 3, "Shared Redo restores transaction")
	var live = journal.document.duplicate(true); var old_revision = journal.revision
	check(journal.review("c000").ok and journal.document == live and journal.revision == old_revision, "Review preserves live workspace and revision")
	check(not journal.apply_commands([edit], "Forbidden", "user").ok, "Review blocks authoring")
	check(journal.apply_commands([edit, {"op": "set_parameters", "values": {"speed": 3.4}}], "Retry", "agent", 0, "request-1").get("duplicate", false), "Idempotent retry survives review and changed revision")
	check(not journal.apply_commands([edit], "Reused", "agent", 0, "request-1").ok, "Different command with same request ID rejected")
	check(journal.fork("c000", "Revision").ok and journal.branches.size() == 2 and journal.branches[0].headId == "c001", "Fork preserves original future")
	var after_fork = journal.apply_commands([{"op": "set_physics", "values": {"strength": 0.82}}], "Physics", "user", journal.revision, "request-2")
	check(after_fork.ok and journal.entries.size() == 3, "Authoring continues on fork")
	check(not journal.apply_commands([edit], "Stale", "mcp", 0, "request-3").ok, "Stale revision rejected")
	journal.agent_write_allowed = false
	check(not journal.apply_commands([edit], "No access", "agent", journal.revision).ok, "Agent capability gate")
	journal.agent_write_allowed = true
	check(journal.begin_gesture("timeline").ok and not journal.undo().ok and not journal.review("c000").ok and not journal.apply_commands([edit], "Busy").ok, "Gesture lock protects authoring and navigation")
	check(journal.end_gesture("timeline").ok, "Gesture owner releases lock")
	var state = journal.export_session(); var restored = Journal.new()
	check(restored.load_session(state).ok and restored.document == journal.document and restored.branches == journal.branches, "Native session roundtrip")
	check(not state.navigation.is_empty() and restored.navigation == state.navigation, "Session roundtrip preserves navigation records")
	var corrupted = state.duplicate(true); corrupted.commits[-1].parentId = "missing"
	check(not restored.load_session(corrupted).ok and restored.document == journal.document, "Malformed session rejected atomically")
	corrupted = state.duplicate(true); corrupted.commits[-1].arguments.commands = "not-an-array"
	check(not restored.load_session(corrupted).ok and restored.document == journal.document, "Malformed command metadata rejected before review")
	corrupted = state.duplicate(true); corrupted.branches[-1].parentBranchId = corrupted.branches[-1].id
	check(not restored.load_session(corrupted).ok, "Cyclic branch metadata rejected")
	var web = JSON.parse_string(FileAccess.get_file_as_string("res://samples/Web_v4_Review_Session.json"))
	check(restored.load_session(web).ok and restored.entries.size() == 9 and restored.branches.size() == 2 and restored.review_id == "c002", "Original v4 web session imports without data conversion")
	check(restored.document.animationLibrary == web.commits[-1].snapshot.animationLibrary, "Web session retains exact animation library")
	var bounded = Journal.new()
	bounded.configure(doc)
	for index in range(63): bounded.fork("c000", "Bounded branch")
	bounded.apply_commands([edit], "Final branch edit")
	bounded.undo()
	var before_limit = bounded.export_session()
	var branch_limit = bounded.apply_commands([edit], "Would create branch 65")
	check(not branch_limit.ok and branch_limit.error.code == "BRANCH_LIMIT" and bounded.export_session() == before_limit, "Automatic branch creation respects the bound atomically")
	bounded.configure(doc)
	var receipt_state = bounded.export_session()
	var noop_commands = [{"op": "set_parameters", "values": {"speed": doc.defaultParameters.speed}}]
	var noop_fingerprint = JSON.stringify(noop_commands, "", true, true).sha256_text()
	for index in range(1024): receipt_state.nativeRequestReceipts["bounded_" + str(index)] = {"fingerprint": noop_fingerprint, "commit_id": "c000"}
	var loaded_limit = bounded.load_session(receipt_state)
	var receipt_limit = bounded.apply_commands(noop_commands, "New request over bound", "agent", bounded.revision, "overflow")
	check(loaded_limit.ok and not receipt_limit.ok and receipt_limit.error.code == "REQUEST_LIMIT" and bounded.request_receipts.size() == 1024 and bounded.apply_commands(noop_commands, "Existing retry", "agent", 0, "bounded_0").get("duplicate", false), "Receipt limit rejects new requests while preserving idempotent retries")
	var graph_journal = Journal.new()
	graph_journal.configure(doc)
	var graph_receipt = {"id":"graph_artifact_0","kind":"graph-scene","sourceCommitId":"c000","sourceRevision":0,"outputNodeId":"output","derivedClipId":"clip:baked_temporary","filename":"GraphPreview.tscn","bytes":2400}
	var recorded = graph_journal.record_artifact(graph_receipt)
	var graph_restored = Journal.new()
	check(recorded.ok and graph_journal.revision == 0 and graph_restored.load_session(graph_journal.export_session()).ok and graph_restored.artifact_events == [graph_receipt], "Graph scene receipt references source output and survives session roundtrip without a source clip")
	var bad_receipt = graph_receipt.duplicate(true)
	bad_receipt.id = "graph_artifact_bad"; bad_receipt.outputNodeId = "speed"
	var bad_parameter = graph_journal.record_artifact(bad_receipt)
	bad_receipt.outputNodeId = "missing"
	check(not bad_parameter.ok and not graph_journal.record_artifact(bad_receipt).ok and graph_journal.artifact_events.size() == 1, "Graph scene receipt rejects parameter and missing source nodes atomically")
	var bad_event = doc.duplicate(true)
	bad_event.events[0].erase("label")
	var bad_lane = doc.duplicate(true)
	bad_lane.events[0].track = 3
	check(not Model.validate_document(bad_event).is_empty() and not Model.validate_document(bad_lane).is_empty(), "Malformed event labels and unsupported lanes are rejected before UI drawing")
	var bad_transition = doc.duplicate(true)
	bad_transition.transitions[0].erase("from")
	check(not Model.validate_document(bad_transition).is_empty(), "Missing transition state names are rejected before UI construction")
	print("CORE RESULT: %d/%d passed" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
