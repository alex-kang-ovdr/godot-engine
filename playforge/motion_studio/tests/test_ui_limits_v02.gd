extends SceneTree
## Regression coverage for bounded native dialogs and large command review.
## Uses real controls/layout and real command-file output; no OS input claim.

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
var studio
var passed = 0
var failed = 0
var max_json_numeric_error = 0.0

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func _initialize() -> void:
	create_timer(120).timeout.connect(func(): push_error("UI limits test timeout"); quit(2))
	call_deferred("_run")

func settle() -> void:
	await process_frame
	await process_frame

func collect(node: Node, class_name_value: String, result: Array) -> void:
	if node.is_class(class_name_value): result.append(node)
	for child in node.get_children(): collect(child, class_name_value, result)

func result_dialog(title: String) -> AcceptDialog:
	for child in studio.get_children():
		if child is AcceptDialog and child.title == title: return child
	return null

func first_difference(before, after, path: String = "") -> Dictionary:
	if before == after: return {}
	if typeof(before) in [TYPE_INT, TYPE_FLOAT] and typeof(after) in [TYPE_INT, TYPE_FLOAT]:
		var numeric_error = absf(float(before) - float(after))
		max_json_numeric_error = maxf(max_json_numeric_error, numeric_error)
		if numeric_error <= 0.000000000001 * maxf(1.0, absf(float(before))): return {}
	if before is Dictionary and after is Dictionary:
		if before.size() != after.size(): return {"path":path,"reason":"dictionary size"}
		for key in before:
			if not after.has(key): return {"path":path + "." + str(key),"reason":"missing key"}
			var difference = first_difference(before[key], after[key], path + "." + str(key))
			if not difference.is_empty(): return difference
		return {}
	if before is Array and after is Array:
		if before.size() != after.size(): return {"path":path,"reason":"array length"}
		for index in range(before.size()):
			var difference = first_difference(before[index], after[index], path + "/" + str(index))
			if not difference.is_empty(): return difference
		return {}
	return {"path":path,"before":before,"after":after,"before_type":typeof(before),"after_type":typeof(after)}

func _run() -> void:
	root.size = Vector2i(1440, 940)
	var initial_children = root.get_child_count()
	studio = Studio.new()
	root.add_child(studio)
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await settle()
	var long_path = "/" + "very_long_directory/".repeat(65) + "result.fbx"
	var report = {"ok":true,"path":long_path,"receipt":{"bytes":24000,"kind":"fbx-export","sha256":"a".repeat(64)},"report":{"large_payload":"x".repeat(80000)}}
	var preserved_report = report.duplicate(true)
	studio._show_result("Long output path regression", report)
	await settle()
	var dialog = result_dialog("Long output path regression")
	check(dialog != null and dialog.size.y <= 600 and dialog.min_size.y <= 600, "A 1000+ character output path cannot inflate the result dialog above 600px")
	var rich = []
	var editors = []
	collect(dialog, "RichTextLabel", rich)
	collect(dialog, "TextEdit", editors)
	check(rich.size() == 1 and not rich[0].fit_content and rich[0].text == long_path and rich[0].tooltip_text == long_path and rich[0].get_combined_minimum_size().y <= 48, "Long path remains fully available in a bounded rich-text region and tooltip")
	check(editors.size() == 1 and editors[0].text.length() <= 49300 and editors[0].text.contains("표시 길이") and not editors[0].editable and report == preserved_report, "Large result details truncate only the displayed text and preserve source data")
	dialog.confirmed.emit()
	await settle()
	check(result_dialog("Long output path regression") == null, "Result dialog confirmation frees the bounded popup")
	studio._show_result("Long error regression", {"ok":false,"path":long_path,"error":{"message":"긴 오류 설명 ".repeat(400)}})
	await settle()
	dialog = result_dialog("Long error regression")
	check(dialog != null and dialog.size.y <= 600, "Long error message and path share a bounded result popup")
	rich = []
	collect(dialog, "RichTextLabel", rich)
	check(rich.size() == 2 and rich.all(func(label): return not label.fit_content and label.get_combined_minimum_size().y <= 48), "Both error message and path avoid content-driven minimum-height growth")
	dialog.canceled.emit()
	await settle()
	studio.import_dialog.popup_centered(Vector2i(720, 600))
	await settle()
	var short_import_height = studio.import_dialog.size.y
	studio.import_dialog.hide()
	studio.import_summary.text = long_path + "\n" + "Imported metadata ".repeat(80)
	studio.import_dialog.popup_centered(Vector2i(720, 600))
	await settle()
	check(not studio.import_summary.fit_content and studio.import_summary.get_combined_minimum_size().y <= 72 and studio.import_dialog.size.y <= short_import_height, "Long import summary keeps its fixed region and cannot inflate the popup")
	studio.import_dialog.hide()

	var normal_commands = [{"op":"set_parameters","values":{"speed":3.2}}]
	studio.controller.apply(normal_commands, "Normal review step")
	var normal_id = studio.controller.journal.cursor_id
	studio.tabs.current_tab = 3
	await settle()
	check(studio.edit_commands.editable and studio.review_edit_buttons.all(func(action): return not action.disabled) and JSON.parse_string(studio.edit_commands.text) == normal_commands, "Normal review commands remain editable and replacement controls stay available")
	var baked = studio.controller.bake_graph({"clip_id":"clip:ui_limits","name":"Large Review Regression","duration_frames":60,"fps":30})
	await settle()
	var large_id = studio.controller.journal.cursor_id
	var full_commands = studio.controller.journal.entry(large_id).arguments.commands.duplicate(true)
	var full_text = JSON.stringify(full_commands, "\t", true, true)
	check(baked.ok and JSON.stringify(full_commands, "  ").length() > studio.INLINE_COMMAND_LIMIT, "Real graph bake produces an oversized asset command for review")
	check(not studio.edit_commands.editable and studio.edit_commands.text.length() < 2000 and studio.edit_commands.text.contains("65,536자") and studio.review_edit_buttons.all(func(action): return action.disabled), "Oversized command shows a small read-only hint and disables inline replacement")
	check(studio.full_review_commands == full_commands and studio.controller.journal.entry(large_id).arguments.commands == full_commands, "Review display limits preserve the exact full command in memory and journal")
	check(studio.diff_text.text.length() <= 49500 and studio.diff_text.text.contains("49,152자"), "Raw diff preview is bounded and clearly identifies truncation")
	var revision = studio.controller.journal.revision
	var count = studio.controller.journal.entries.size()
	studio._review_edit(true)
	check(studio.controller.journal.revision == revision and studio.controller.journal.entries.size() == count, "Direct oversized replacement attempt is guarded independently of disabled buttons")
	var path = "user://ui_limits_commands_" + str(Time.get_ticks_usec()) + ".json"
	var exported = studio._save_review_commands(path)
	var bytes = FileAccess.get_file_as_bytes(path)
	# Godot parses JSON numbers as floats and may round a decimal by one binary ULP.
	# File bytes must match exactly; every parsed leaf also receives a tight check.
	var parsed_difference = first_difference(full_commands, JSON.parse_string(bytes.get_string_from_utf8()))
	if not parsed_difference.is_empty(): print("COMMAND_PRECISION ", parsed_difference)
	check(exported.ok and exported.sourceCommitId == large_id and exported.commands == full_commands.size() and bytes == full_text.to_utf8_buffer() and parsed_difference.is_empty(), "Command JSON export writes the exact complete selected payload with source identity")
	print("JSON numeric parse maximum absolute error: ", max_json_numeric_error)
	check(studio.controller.journal.revision == revision and studio.controller.journal.entries.size() == count, "Command export does not create an authoring mutation")
	DirAccess.remove_absolute(path)
	studio.controller.review(normal_id)
	await settle()
	check(studio.edit_commands.editable and studio.review_edit_buttons.all(func(action): return not action.disabled) and studio.full_review_commands == normal_commands, "Returning to a normal step restores editable JSON and the exact selection payload")
	var draft = JSON.stringify([{"op":"set_parameters","values":{"speed":1.75}}], "  ")
	studio.edit_commands.text = draft
	studio._refresh()
	check(studio.edit_commands.text == draft, "Unrelated refresh of the same entry preserves an in-progress command draft")
	studio.controller.review(large_id)
	await settle()
	check(not studio.edit_commands.editable and studio.full_review_commands == full_commands, "Returning to the large step restores its guard and complete export payload")
	var weak = weakref(studio)
	studio.queue_free(); studio = null
	await settle()
	check(weak.get_ref() == null and root.get_child_count() == initial_children, "Large review and dialog teardown leave no detached UI nodes")
	print("UI LIMITS V02 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
