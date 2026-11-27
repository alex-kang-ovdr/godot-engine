extends SceneTree

const Controller = preload("res://addons/playforge_motion/controller.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
var passed = 0
var failed = 0
var controllers = []
var directory = ""

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func create_controller():
	var controller = Controller.new()
	root.add_child(controller)
	controller.configure()
	controllers.append(controller)
	return controller

func write_text(path: String, text: String) -> void:
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func read_session(path: String) -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func no_temporary_files() -> bool:
	for path in DirAccess.get_files_at(directory):
		if path.contains(".motion-tmp-"): return false
	return true

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	directory = "user://controller_v02_" + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var a_path = directory + "/session_a.json"
	var b_path = directory + "/session_b.json"
	var c = create_controller()
	check(c.saved_path == "" and c.is_dirty(), "New workspace starts unsaved with no implicit destination")
	c.apply([{"op":"set_parameters","values":{"speed":3.1}}], "First session edit")
	check(c.save_session(a_path).ok and c.saved_path == a_path and not c.is_dirty(), "Atomic first save assigns this journal's destination and clean stamp")
	c.apply([{"op":"set_parameters","values":{"speed":4.4}}], "Second session edit")
	check(c.is_dirty() and c.save_session(a_path).ok and read_session(a_path).commits[-1].snapshot.defaultParameters.speed == 4.4 and not c.is_dirty(), "Atomic save replaces an existing file with the latest complete session")
	check(no_temporary_files(), "Successful atomic saves leave no temporary files")
	var original_a = c.journal
	write_text(b_path, FileAccess.get_file_as_string("res://samples/Web_v4_Review_Session.json"))
	var unchanged_b = FileAccess.get_file_as_string(b_path)
	check(c.load_session(b_path).ok and c.journal != original_a and c.saved_path == b_path and not c.is_dirty(), "Loaded journal owns its own path and saved stamp")
	var loaded_b = c.journal
	c.history_undo().undo()
	check(c.journal == original_a and c.saved_path == a_path and not c.is_dirty(), "Native Undo of session load restores the original path and clean stamp")
	check(c.save_session(c.saved_path).ok and FileAccess.get_file_as_string(b_path) == unchanged_b, "Saving after session-load Undo cannot overwrite the loaded session file")
	c.history_undo().redo()
	check(c.journal == loaded_b and c.saved_path == b_path and not c.is_dirty(), "Native Redo restores the loaded journal's destination")
	write_text(directory + "/invalid.json", "{broken json")
	var history_count = c.history_undo().get_history_count()
	check(not c.load_session(directory + "/invalid.json").ok and c.journal == loaded_b and c.saved_path == b_path and c.history_undo().get_history_count() == history_count, "Malformed load leaves active journal, destination and native history intact")
	c.review("c000")
	check(c.is_dirty(), "Persisted review cursor participates in the saved-state stamp")
	var blocked_path = directory + "/nonempty_directory"
	DirAccess.make_dir_absolute(blocked_path)
	write_text(blocked_path + "/keep.txt", "preserved")
	var failure = c.save_session(blocked_path)
	check(not failure.ok and c.saved_path == b_path and c.is_dirty() and FileAccess.get_file_as_string(b_path) == unchanged_b and FileAccess.get_file_as_string(blocked_path + "/keep.txt") == "preserved", "Failed final rename preserves existing data and dirty state")
	check(no_temporary_files(), "Failed final rename removes only its temporary file")

	var replacement = create_controller()
	var edit = {"op":"asset_set_key","clip_id":"clip:walk","bone_id":"UpperLeg_L","property":"rotation","axis":"x","frame":15,"value":18}
	replacement.apply([edit], "Step to replace")
	replacement.apply([{"op":"set_parameters","values":{"speed":5.0}}], "Original future")
	var replacement_path = directory + "/replacement.json"
	replacement.save_session(replacement_path)
	replacement.review("c001")
	var prior_journal = replacement.journal
	var prior_state = prior_journal.export_session()
	var prior_count = replacement.history_undo().get_history_count()
	var bad = replacement.replace_review_step([{"op":"set_node","node_id":"missing","values":{"label":"Invalid"}}])
	check(not bad.ok and replacement.journal == prior_journal and replacement.journal.export_session() == prior_state and replacement.history_undo().get_history_count() == prior_count, "Invalid replacement creates no branch, journal swap or Undo action")
	var revised = edit.duplicate(true); revised.value = 12
	var replaced = replacement.replace_review_step([revised], "Replace reviewed key")
	var staged = replacement.journal
	check(replaced.ok and staged != prior_journal and staged.branches.size() == prior_journal.branches.size() + 1 and replacement.history_undo().get_history_count() == prior_count + 1, "Reviewed step replacement stages fork and edit as one native Undo action")
	check(staged.entry("c002").snapshot.defaultParameters.speed == 5.0 and staged.document.defaultParameters.speed == 2.2 and prior_journal.export_session() == prior_state, "Replacement preserves original future and starts from the selected parent")
	check(replacement.saved_path == replacement_path and replacement.is_dirty(), "Replacement retains the intended path and is explicitly unsaved")
	check(replacement.undo().ok and replacement.journal == prior_journal and replacement.journal.review_id == "c001", "One Undo restores the exact original review workspace")
	replacement.history_undo().redo()
	check(replacement.journal == staged and Model.entity(Model.channel(staged.document.animationLibrary.clips["clip:walk"],"UpperLeg_L","rotation","x")["keys"],"key_15").value == 12, "Native Redo restores the replacement branch and edited key")

	var locked = create_controller()
	locked.apply([edit], "Gesture baseline")
	var locked_journal = locked.journal
	locked.journal.begin_gesture("independent_owner")
	check(not locked.replace_review_step([revised]).ok and locked.journal == locked_journal, "Replacement respects Journal gesture lock independently of UI busy")
	check(not locked.load_session(b_path).ok and locked.journal == locked_journal, "Session loading respects Journal gesture lock independently of UI busy")
	check(not locked.bake_graph({"duration_frames":2}).ok, "Graph Bake respects Journal gesture lock independently of UI busy")
	locked.journal.end_gesture("independent_owner")

	var graph = create_controller()
	var source_id = graph.journal.cursor_id
	var bake = graph.bake_graph({"clip_id":"clip:baked_v02","name":"Graph Controller Test","duration_frames":6,"fps":30,"parameters":{"speed":1.1}})
	check(bake.ok and graph.journal.document.animationLibrary.clips.has("clip:baked_v02") and graph.journal.entries.size() == 2 and graph.history_undo().get_history_count() == 1, "Graph Bake creates a real editable clip in one authoring transaction")
	if bake.ok:
		var baked = graph.journal.document.animationLibrary.clips["clip:baked_v02"]
		check(baked.source.kind == "graph-bake" and baked.source.commitId == source_id and baked.source.revision == 0 and baked.source.has("graphBake") and baked.source.graphBake.parameters.speed == 1.1, "Bake provenance preserves source commit and the full graph recipe")
		check(graph.undo().ok and not graph.journal.document.animationLibrary.clips.has("clip:baked_v02") and graph.redo().ok and graph.journal.document.animationLibrary.clips.has("clip:baked_v02"), "Graph Bake participates in ordinary native Undo and Redo")
	var before_duplicate = graph.journal.export_session()
	check(not graph.bake_graph({"clip_id":"clip:baked_v02","duration_frames":2}).ok and graph.journal.export_session() == before_duplicate, "Duplicate Bake clip ID fails without partial authoring changes")
	graph.review("c000")
	check(not graph.bake_graph({"duration_frames":2}).ok, "Read-only review cannot author a graph bake")
	var before_export_revision = graph.journal.revision
	var exported = graph.export_graph_scene(directory + "/reviewed_graph.tscn", {"duration_frames":3,"output_id":""})
	check(exported.ok and exported.get("receipt_recorded", false) and graph.journal.revision == before_export_revision and graph.artifacts[-1].sourceCommitId == "c000" and graph.artifacts[-1].outputNodeId == "output", "Graph scene export from review records the resolved output and exact source without authoring")
	if exported.ok:
		var packed = ResourceLoader.load(directory + "/reviewed_graph.tscn", "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
		var instance = packed.instantiate()
		check(instance.get_node("Skeleton3D").get_bone_count() == 17 and instance.get_node("AnimationPlayer").get_animation_list().size() == 1, "Exported scene reloads with an actual skeleton and animation")
		instance.free()
	check(graph.save_session(directory + "/graph_session.json").ok and read_session(directory + "/graph_session.json").artifactEvents[-1].kind == "graph-scene", "Graph scene provenance persists in the saved session")
	graph.review("")
	var renamed_output = graph.apply([
		{"op":"remove_node","node_id":"output"},
		{"op":"add_node","node":{"id":"final_pose","type":"output","label":"Final","x":700,"y":200}},
		{"op":"connect_nodes","from":"footik","to":"final_pose","port":"pose"}
	], "Use a different output ID")
	var alternate_export = graph.export_graph_scene(directory + "/alternate_output.tscn", {"duration_frames":2})
	check(renamed_output.ok and alternate_export.ok and alternate_export.get("receipt_recorded", false) and graph.artifacts[-1].outputNodeId == "final_pose", "Implicit output selection preserves IO's resolved non-default node ID")
	for controller in controllers: controller.free()
	# Only paths created under this unique test directory are removed.
	for path in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory + "/" + path)
	DirAccess.remove_absolute(blocked_path + "/keep.txt")
	DirAccess.remove_absolute(blocked_path)
	DirAccess.remove_absolute(directory)
	print("CONTROLLER V02 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
