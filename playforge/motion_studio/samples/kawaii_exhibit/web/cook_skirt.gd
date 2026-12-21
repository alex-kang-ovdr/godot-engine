extends SceneTree

const OUTPUT_PATH := "res://local/kawaii-map/SkirtFinal.bytes"
const TEMP_GLB_PATH := "res://local/test-results/SkirtFinal.glb"

func _initialize() -> void:
	call_deferred("_run")

func _fail(message: String) -> void:
	printerr("FAIL: ", message)
	quit(1)

func _load_fbx(path: String) -> Node3D:
	var document := FBXDocument.new()
	var state := FBXState.new()
	var error := document.append_from_file(path, state)
	if error != OK:
		push_error("FBX import failed (%s): %s" % [path, error_string(error)])
		return null
	return document.generate_scene(state) as Node3D

func _skeletons(root_node: Node) -> Array:
	var out: Array = []
	if root_node is Skeleton3D:
		out.append(root_node)
	out.append_array(root_node.find_children("*", "Skeleton3D", true, false))
	return out

func _safe_clip_name(raw_name: String, index: int) -> String:
	if index == 0:
		return "CheckSkirt"
	var safe := raw_name.validate_node_name()
	return safe if not safe.is_empty() and safe != "RESET" else "CheckSkirt_%d" % index

func _retarget_animations(source_root: Node, target_root: Node3D, target_skeleton: Skeleton3D) -> Dictionary:
	var players := source_root.find_children("*", "AnimationPlayer", true, false)
	if source_root is AnimationPlayer:
		players.push_front(source_root)
	if players.is_empty():
		return {"ok": false, "error": "A_CheckSkirt.fbx has no AnimationPlayer"}
	var source_player := players[0] as AnimationPlayer
	var target_player := AnimationPlayer.new()
	target_player.name = "CheckSkirtAnimations"
	target_player.root_node = NodePath("..")
	target_root.add_child(target_player)
	var library := AnimationLibrary.new()
	var matched_tracks := 0
	var skipped_tracks := 0
	var exported_clips := 0
	for raw_name in source_player.get_animation_list():
		var clip_name := str(raw_name)
		if clip_name == "RESET":
			continue
		var source_animation := source_player.get_animation(clip_name)
		if source_animation == null:
			continue
		var animation := source_animation.duplicate(true) as Animation
		for track_idx in animation.get_track_count():
			var source_path: NodePath = animation.track_get_path(track_idx)
			var bone_name := ""
			if source_path.get_subname_count() > 0:
				bone_name = str(source_path.get_subname(source_path.get_subname_count() - 1))
			if bone_name.is_empty() or target_skeleton.find_bone(bone_name) < 0:
				skipped_tracks += 1
				animation.track_set_enabled(track_idx, false)
				continue
			var skeleton_path: NodePath = target_root.get_path_to(target_skeleton)
			animation.track_set_path(track_idx, NodePath("%s:%s" % [str(skeleton_path), bone_name]))
			matched_tracks += 1
		var destination_name := "CheckSkirt" if exported_clips == 0 else _safe_clip_name(clip_name, exported_clips)
		while library.has_animation(destination_name):
			destination_name += "_"
		var add_error := library.add_animation(destination_name, animation)
		if add_error != OK:
			return {"ok": false, "error": "Cannot register animation %s: %s" % [destination_name, error_string(add_error)]}
		exported_clips += 1
	if exported_clips == 0 or matched_tracks == 0:
		return {"ok": false, "error": "No retargetable animation tracks found (clips=%d matched=%d skipped=%d)" % [exported_clips, matched_tracks, skipped_tracks]}
	var library_error := target_player.add_animation_library("", library)
	if library_error != OK:
		return {"ok": false, "error": "Cannot attach CheckSkirt animation library: %s" % error_string(library_error)}
	return {"ok": true, "clips": exported_clips, "matched": matched_tracks, "skipped": skipped_tracks, "player": target_player}

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		_fail("Usage: --script res://addons/motion_studio_kawaii/web/cook_skirt.gd -- <SKM_Skirt.fbx> <A_CheckSkirt.fbx>")
		return
	var mesh_path := ProjectSettings.globalize_path(str(args[0])) if str(args[0]).begins_with("res://") else str(args[0])
	var animation_path := ProjectSettings.globalize_path(str(args[1])) if str(args[1]).begins_with("res://") else str(args[1])
	if not FileAccess.file_exists(mesh_path):
		_fail("Skirt mesh FBX does not exist: " + mesh_path)
		return
	if not FileAccess.file_exists(animation_path):
		_fail("Skirt animation FBX does not exist: " + animation_path)
		return
	var model := _load_fbx(mesh_path)
	if model == null:
		_fail("Could not import skirt mesh FBX")
		return
	var mesh_rigs := _skeletons(model)
	if mesh_rigs.size() != 1:
		model.free()
		_fail("SKM_Skirt.fbx must contain exactly one Skeleton3D; found %d" % mesh_rigs.size())
		return
	var skeleton := mesh_rigs[0] as Skeleton3D
	root.add_child(model)
	var target_bone_names := PackedStringArray()
	var skirt_bone_count := 0
	for index in skeleton.get_bone_count():
		var bone_name := skeleton.get_bone_name(index)
		target_bone_names.append(bone_name)
		if bone_name.begins_with("skirt_"):
			skirt_bone_count += 1
	if skirt_bone_count != 80:
		printerr("WARN expected 80 skirt chain bones, imported %d (total rig bones %d)" % [skirt_bone_count, skeleton.get_bone_count()])
	var anim_root := _load_fbx(animation_path)
	if anim_root == null:
		model.free()
		_fail("Could not import A_CheckSkirt.fbx")
		return
	var anim_rigs := _skeletons(anim_root)
	if anim_rigs.size() != 1:
		anim_root.free()
		model.free()
		_fail("A_CheckSkirt.fbx must contain exactly one source Skeleton3D; found %d" % anim_rigs.size())
		return
	var source_skeleton := anim_rigs[0] as Skeleton3D
	var source_bone_count := source_skeleton.get_bone_count()
	var matching_bones := 0
	var unmatched_bones := PackedStringArray()
	for index in source_skeleton.get_bone_count():
		var name := source_skeleton.get_bone_name(index)
		if skeleton.find_bone(name) >= 0:
			matching_bones += 1
		else:
			unmatched_bones.append(name)
	var anim_result := _retarget_animations(anim_root, model, skeleton)
	anim_root.free()
	if not bool(anim_result.get("ok", false)):
		model.free()
		_fail(str(anim_result.get("error", "Animation retarget failed")))
		return
	print("FBX target bones=", skeleton.get_bone_count(), " skirt bones=", skirt_bone_count, " source bones=", source_bone_count,
		" matching bones=", matching_bones, " unmatched=", unmatched_bones.size(),
		" clips=", anim_result.clips, " tracks matched=", anim_result.matched, " skipped=", anim_result.skipped)
	print("TARGET_BONES ", ", ".join(target_bone_names))
	var output_player: AnimationPlayer = anim_result.player
	var preview_name := str(output_player.get_animation_list()[0])
	output_player.play(preview_name)
	output_player.advance(0.0)
	var gltf_document := GLTFDocument.new()
	var gltf_state := GLTFState.new()
	var export_error := gltf_document.append_from_scene(model, gltf_state)
	if export_error != OK:
		model.free()
		_fail("Cannot convert retargeted scene to GLB state: " + error_string(export_error))
		return
	var temp_path := ProjectSettings.globalize_path(TEMP_GLB_PATH)
	var final_path := ProjectSettings.globalize_path(OUTPUT_PATH)
	DirAccess.make_dir_recursive_absolute(temp_path.get_base_dir())
	DirAccess.make_dir_recursive_absolute(final_path.get_base_dir())
	var write_error := gltf_document.write_to_filesystem(gltf_state, temp_path)
	model.free()
	if write_error != OK:
		_fail("Cannot write temporary GLB: " + error_string(write_error))
		return
	var copy_error := DirAccess.copy_absolute(temp_path, final_path)
	DirAccess.remove_absolute(temp_path)
	if copy_error != OK:
		_fail("Cannot copy completed GLB to SkirtFinal.bytes: " + error_string(copy_error))
		return
	# Verify the produced .bytes is self-contained and still carries the retargeted clip.
	var verify_document := GLTFDocument.new()
	var verify_state := GLTFState.new()
	var verify_file := FileAccess.open(final_path, FileAccess.READ)
	if verify_file == null or verify_document.append_from_buffer(verify_file.get_buffer(verify_file.get_length()), "", verify_state) != OK:
		_fail("Output .bytes is not a readable GLB")
		return
	var verify_root := verify_document.generate_scene(verify_state)
	if verify_root == null:
		_fail("Output GLB scene could not be generated")
		return
	var verified_rigs := _skeletons(verify_root)
	if verified_rigs.size() != 1:
		verify_root.free()
		_fail("Output GLB does not contain exactly one skeleton")
		return
	var verified_skirt_bones := 0
	for index in (verified_rigs[0] as Skeleton3D).get_bone_count():
		if (verified_rigs[0] as Skeleton3D).get_bone_name(index).begins_with("skirt_"):
			verified_skirt_bones += 1
	var verify_players := verify_root.find_children("*", "AnimationPlayer", true, false)
	var has_check_skirt := false
	var verify_track_count := 0
	for player_node in verify_players:
		var verified_player := player_node as AnimationPlayer
		if verified_player.has_animation("CheckSkirt"):
			has_check_skirt = true
			var verified_animation := verified_player.get_animation("CheckSkirt")
			verify_track_count = verified_animation.get_track_count()
			for track_index in verify_track_count:
				var track_path: NodePath = verified_animation.track_get_path(track_index)
				if track_path.get_subname_count() > 0:
					var animated_bone := str(track_path.get_subname(track_path.get_subname_count() - 1))
					if (verified_rigs[0] as Skeleton3D).find_bone(animated_bone) < 0:
						has_check_skirt = false
						break
	if not has_check_skirt or verify_track_count == 0 or verified_skirt_bones != 80:
		verify_root.free()
		_fail("Output GLB validation failed (clip=%s tracks=%d skirt_bones=%d)" % [has_check_skirt, verify_track_count, verified_skirt_bones])
		return
	print("PASS wrote self-contained GLB ", OUTPUT_PATH, " bytes=", FileAccess.get_file_as_bytes(final_path).size(),
		" skirt bones=", verified_skirt_bones, " clip=CheckSkirt tracks=", verify_track_count)
	verify_root.free()
	quit(0)
