extends SceneTree
## Connected native Studio integration: batch selection, IK drafts, cached poses,
## Agent review gates and snapshot restoration. OS pointer QA is documented separately.

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const TRACK = "UpperLeg_L.rotation.x"
var studio
var passed := 0
var failed := 0

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func _initialize() -> void:
	create_timer(90).timeout.connect(func(): push_error("Studio v0.3 timeout"); quit(2))
	call_deferred("_run")

func settle() -> void:
	await process_frame
	await process_frame

func key(id: String) -> Dictionary:
	return Model.entity(studio.controller.journal.document.animationLibrary.clips["clip:walk"].tracks[TRACK]["keys"], id)

func select_option(option: OptionButton, value: String) -> bool:
	for index in option.item_count:
		if str(option.get_item_metadata(index)) == value:
			option.select(index)
			option.item_selected.emit(index)
			return true
	return false

func _run() -> void:
	root.size = Vector2i(2200, 1500)
	var children = root.get_child_count()
	studio = Studio.new()
	root.add_child(studio)
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await settle()
	check(studio.built and studio.graph_program != null and studio.graph_last_result.ok, "Studio constructs with one prepared graph and actual evaluated pose")
	var program = studio.graph_program
	var revision = studio.controller.journal.revision
	studio.network_seconds = 0.42
	studio._refresh_network_pose()
	check(studio.graph_program == program and studio.controller.journal.revision == revision, "Time preview reuses the prepared graph without a commit")
	studio.clip_id = "clip:walk"
	studio.bone_id = "UpperLeg_L"
	studio.property_name = "rotation"
	studio.axis = "x"
	studio._refresh()
	var source = studio._clip().tracks[TRACK]["keys"]
	var selected = [{"track_id":TRACK,"key_id":source[1].id},{"track_id":TRACK,"key_id":source[2].id}]
	var first_frame = source[1].frame
	var second_frame = source[2].frame
	studio._restore_batch_selection(selected)
	check(studio.batch_selection.size() == 2 and studio.key_selection_label.text.contains("2개") and not studio.batch_buttons.move.disabled, "Multi-key selection updates connected toolbar and count")
	var entries = studio.controller.journal.entries.size()
	var actions = studio.controller.history_undo().get_history_count()
	studio.key_shift.value = 2
	studio.batch_buttons.move.pressed.emit()
	check(key(selected[0].key_id).frame == first_frame + 2 and key(selected[1].key_id).frame == second_frame + 2, "Move toolbar applies one offset to both selected keys")
	check(studio.controller.journal.entries.size() == entries + 1 and studio.controller.history_undo().get_history_count() == actions + 1, "Batch movement records one commit and one native Undo")
	check(studio.timeline.get_selected_keys().size() == 2 and studio.batch_selection.size() == 2, "Selected IDs survive Model commit and Studio refresh")
	studio.controller.undo()
	check(key(selected[0].key_id).frame == first_frame and key(selected[1].key_id).frame == second_frame, "One Undo restores both original key positions")
	studio.controller.redo()
	check(key(selected[0].key_id).frame == first_frame + 2 and studio.timeline.get_selected_keys().size() == 2, "Redo restores the moved keys and selection")
	studio.batch_buttons.copy.pressed.emit()
	check(studio.key_clipboard.get("keys", []).size() == 2 and not studio.batch_buttons.paste.disabled, "Copy toolbar produces a reusable semantic key clipboard")
	studio.frame = 4
	studio.batch_buttons.paste.pressed.emit()
	var pasted = studio.timeline.get_selected_keys()
	check(pasted.size() == 2 and pasted[0].key_id != selected[0].key_id and key(pasted[0].key_id).frame == 4, "Paste generates new selected IDs at the requested frame")
	check(key(pasted[1].key_id).frame - key(pasted[0].key_id).frame == second_frame - first_frame, "Paste preserves the source frame spacing")
	var snapshot = studio.controller.journal.document.duplicate(true)
	entries = studio.controller.journal.entries.size()
	studio.frame = 4
	var collision = studio._paste_keys()
	check(not collision.ok and studio.controller.journal.document == snapshot and studio.controller.journal.entries.size() == entries, "Colliding paste is atomic and leaves authoring/history unchanged")
	studio._transform_keys("interpolation", 0, 0, "step")
	check(key(pasted[0].key_id).interpolation == "step" and key(pasted[1].key_id).interpolation == "step", "Batch interpolation edits every selected key")
	var live_id = studio.controller.journal.cursor_id
	studio.controller.review("c000")
	check(studio.timeline._read_only and studio.batch_buttons.move.disabled and studio.batch_buttons.paste.disabled and studio.agent_panel.apply_button.disabled, "Review locks batch authoring and Agent Apply together")
	studio._restore_batch_selection(selected)
	check(not studio.batch_buttons.copy.disabled, "Review still permits copying a selected historical key group")
	studio.controller.review()
	check(not studio.batch_buttons.move.disabled and studio.controller.journal.cursor_id == live_id, "Live restores the writable toolbar without changing the current commit")

	studio.tabs.current_tab = 1
	studio.selected_node_id = "footik"
	# Find the IK node by type rather than assuming a product-specific node name.
	for node in studio._doc().nodes:
		if node.type == "ik": studio.selected_node_id = node.id; break
	studio._refresh_node_inspector()
	check(studio.node_fields.has("ik_tip_bone") and not studio._node_setting_values().has("ik_target"), "Unconfigured IK is editable without sending invalid empty chain settings")
	check(select_option(studio.node_fields.ik_tip_bone, "Foot_L"), "IK Tip selector lists bones from the actual current skeleton")
	studio._fill_ik_from_tip()
	var values = studio._node_setting_values()
	check(values.ik_root_bone == "UpperLeg_L" and values.ik_mid_bone == "LowerLeg_L" and values.ik_tip_bone == "Foot_L", "Tip helper derives the two ancestors from the current rig")
	studio.node_fields.ik_target_y.value += 0.15
	studio.node_fields.ik_target_z.value += 0.16
	var before_ik = studio.controller.journal.document.duplicate(true)
	entries = studio.controller.journal.entries.size()
	revision = studio.controller.journal.revision
	studio._preview_node_settings()
	check(studio.node_draft_active and studio.graph_last_result.ok and studio.graph_last_result.ik.has(studio.selected_node_id), "Node Preview evaluates the actual two-bone solver on a temporary graph")
	check(studio.controller.journal.document == before_ik and studio.controller.journal.entries.size() == entries and studio.controller.journal.revision == revision, "IK draft preview leaves authoring, history and revision unchanged")
	check(studio.network_bake_button.disabled and studio.network_scene_button.disabled and not studio.network_preview._ik_markers.is_empty(), "Draft disables output actions and renders target/pole markers")
	studio.node_fields.ik_target_z.value += 0.02
	check(not studio.node_draft_active and studio.network_preview._ik_markers.is_empty(), "Changing a draft setting invalidates its pose and removes stale IK markers")
	studio._preview_node_settings()
	program = studio.graph_program
	studio._apply_node_settings()
	var ik_commit = studio.controller.journal.cursor_id
	check(not studio.node_draft_active and studio.graph_program != program and studio.graph_last_result.ik.has(studio.selected_node_id), "Apply commits the settings and replaces the prepared graph snapshot")
	check(studio.controller.journal.entries.size() == entries + 1 and not studio.network_bake_button.disabled and not studio.network_scene_button.disabled, "Applied IK becomes one recorded action and enables Bake/Scene")
	studio.controller.undo()
	check(studio.controller.journal.document == before_ik and studio.network_preview._ik_markers.is_empty(), "Undo removes configured IK and restores the prior evaluated pose")
	studio.controller.redo()
	check(studio.controller.journal.cursor_id == ik_commit and not studio.network_preview._ik_markers.is_empty(), "Redo restores configured IK and target overlay")
	var ik_id = studio.selected_node_id
	studio.node_fields.weight.value = 0.5
	studio._preview_node_settings()
	check(studio.node_draft_active and studio.graph_last_result.ik[ik_id].weight == 0.5, "A second draft previews the new IK influence")
	studio.graph.node_selected.emit(studio.graph.get_node("locomotion"))
	check(not studio.node_draft_active and not studio.network_bake_button.disabled and studio.graph_last_result.ik[ik_id].weight == 1.0, "Selecting another node discards the old draft and immediately restores authored pose and output actions")
	studio.controller.review("c000")
	check(studio.network_preview._ik_markers.is_empty() and studio.network_bake_button.disabled, "Historical review evaluates its own prepared graph without current IK")
	studio.controller.review()
	check(not studio.network_preview._ik_markers.is_empty(), "Returning Live restores the current prepared IK result")

	studio.tabs.current_tab = 4
	studio.agent_panel.set_commands([{"op":"set_parameters","values":{"speed":4.25}}])
	check(studio.agent_panel.apply_button.disabled, "Agent proposal cannot apply before a successful review")
	studio.agent_panel.preview_button.pressed.emit()
	check(not studio.agent_panel.apply_button.disabled and studio.agent_panel.changes_tree.get_root().get_first_child() != null, "Connected Agent preview displays semantic changes and enables Apply")
	studio.controller.apply([{"op":"set_parameters","values":{"speed":3.8}}], "Concurrent user edit")
	check(studio.agent_panel.apply_button.disabled and studio.agent_panel.status_label.text == "STALE PREVIEW", "A user edit invalidates the Agent proposal's expected revision")
	studio.agent_panel.preview_button.pressed.emit()
	entries = studio.controller.journal.entries.size()
	studio.agent_panel.apply_button.pressed.emit()
	check(studio.controller.journal.document.defaultParameters.speed == 4.25 and studio.controller.journal.entries.size() == entries + 1 and studio.agent_panel.status_label.text == "APPLIED", "Reviewed Agent proposal applies once through the common controller")
	studio.controller.undo()
	check(studio.controller.journal.document.defaultParameters.speed == 3.8, "Native Undo restores the value before Agent Apply")
	var weak = weakref(studio)
	studio.queue_free(); studio = null
	await settle()
	check(weak.get_ref() == null and root.get_child_count() == children, "Studio teardown releases all preview and panel nodes")
	print("STUDIO V03 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
