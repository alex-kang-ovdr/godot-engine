extends SceneTree

const Replay = preload("replay.gd")

func _initialize() -> void:
	_verify.call_deferred()

func _verify() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [1, 2]:
		push_error("Expected an absolute replay directory and optionally a screenshot directory")
		quit(1)
		return
	var textures := args[0].get_base_dir().path_join("paragon_textures")
	var capture := args[1] if args.size() == 2 else ""
	if not capture.is_empty() and (DisplayServer.get_name() == "headless" or DirAccess.make_dir_recursive_absolute(capture) != OK):
		push_error("Screenshots require a graphical renderer and writable directory: " + capture)
		quit(1)
		return
	var player := Replay.new()
	root.add_child(player)
	var ten_environment := player.camera.environment
	player.command({"type":"wire","value":true})
	for id in Replay.IDS:
		var header := _read(args[0].path_join(id + ".bin"))
		if not header.has_all(["sections", "bone_count", "wire"]) or not await player.prepare_model(id, header, textures):
			push_error("Cannot prepare " + id)
			quit(1)
			return
		if player.rig.get_child_count() != header.sections.size() or not _check_cards(player):
			push_error("Invalid section count or alpha transition on " + id)
			quit(1)
			return
		for clip in 3:
			var file := args[0].path_join("%s-%d.bin" % [id,clip])
			var data := _read(file)
			if not data.get("frames") is Array or data.frames.size() != int(header.lengths[clip]) or data.frames[0].get("us") != 0:
				push_error("Invalid frame count or initial timing in " + file)
				quit(1)
				return
			player.frames = data.frames
			var n := player.frames.size()
			for f in [0,n/2,n-1]:
				var sample: Dictionary = player.frames[f]
				if not sample.has_all(["skin", "cloth", "sim", "us"]) or sample.skin.size() != header.bone_count or sample.cloth.size() != player.dynamic.size() or sample.sim.is_empty() or not is_finite(sample.us) or (f != 0 and sample.us <= 0):
					push_error("Invalid sample %s frame %d" % [file, f])
					quit(1)
					return
				player.draw_frame(f)
				if player.shown != f or not player.wire.mesh:
					push_error("Missing wire mesh or wrong frame in %s frame %d" % [file, f])
					quit(1)
					return
				for section in player.dynamic:
					if not section.node.mesh or not section.node.mesh.get_aabb().is_finite():
						push_error("Invalid cloth geometry in %s frame %d" % [file, f])
						quit(1)
						return
			if clip == 0:
				if not _check_materials(player, id, header.sections, textures, ten_environment):
					push_error("Material or tangent check failed on " + id)
					quit(1)
					return
				if not capture.is_empty() and not await _capture(player, capture.path_join(id + ".png")):
					push_error("Cannot capture " + id)
					quit(1)
					return
			await process_frame
		print("PASS ",id," bones=",player.rig.get_bone_count()," cards=",player.cards.size()," wire=",player.edges.size()/2)
	quit()

func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = bytes_to_var(FileAccess.get_file_as_bytes(path))
	return data if data is Dictionary else {}

func _check_cards(player: Replay) -> bool:
	# Check the actual rendered material as well as the original card reference.
	var bindings := {}
	for node in player.rig.get_children():
		if node.material_override in player.cards:
			bindings[node] = node.material_override
	if bindings.values().size() < player.cards.size():
		return false
	for alpha in [false, true]:
		player.command({"type":"alpha", "value":alpha})
		if player.translucent != alpha:
			return false
		for node in bindings:
			var card: Material = bindings[node]
			if card not in player.cards:
				return false
			if card is ShaderMaterial:
				var expected: Material = card if alpha else player.opaque_cards.get(card)
				if not expected or node.material_override != expected or (not alpha and expected == card):
					return false
			elif card is StandardMaterial3D:
				if node.material_override != card or (card.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED) != alpha:
					return false
			else:
				return false
	return true

func _check_materials(player: Replay, id: String, sections: Array, textures: String, ten_environment: Environment) -> bool:
	if id.begins_with("ten_"):
		for node in player.rig.get_children():
			if not node.material_override is StandardMaterial3D:
				return false
		return player.cards.is_empty() and player.opaque_cards.is_empty() and player.camera.environment == ten_environment

	var manifest := textures.path_join(id).path_join("materials.json")
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest))
	if not data is Dictionary or not data.get("materials") is Dictionary:
		return false
	var bound := 0
	var pbr := 0
	for i in sections.size():
		var section: Dictionary = sections[i]
		if not data.materials.has(section.name):
			continue # Procedural cloth may have no authored material slot.
		var node := player.rig.get_child(i) as MeshInstance3D
		var mat := node.material_override as ShaderMaterial
		if not mat or not mat.shader:
			push_error("Missing studio shader for " + section.name)
			return false
		bound += 1
		var maps: Dictionary = data.materials[section.name].get("textures", {})
		for uniform_name in ["tex_pbr_mrsa", "tex_normal", "tex_alpha"]:
			if not maps.has(uniform_name):
				continue
			if not mat.get_shader_parameter("use_" + uniform_name) or not mat.get_shader_parameter(uniform_name) is Texture2D:
				push_error("Missing %s on %s" % [uniform_name, section.name])
				return false
			if uniform_name == "tex_alpha" and mat not in player.cards:
				return false
			if uniform_name == "tex_pbr_mrsa":
				pbr += 1
		if maps.has("tex_normal") and not _valid_tangents(node.mesh):
			push_error("Invalid tangent basis for " + section.name)
			return false
	print("MATERIALS ", id, " shaders=", bound, " pbr=", pbr)
	# The original Gideon manifest has no MRSA maps or hair alpha.
	return bound > 0 and (id == "gideon_default" or (pbr > 0 and not player.cards.is_empty()))

func _valid_tangents(mesh: Mesh) -> bool:
	if not mesh or not mesh.get_surface_count():
		return false
	var arrays := mesh.surface_get_arrays(0)
	if not arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array:
		return false
	var tangent: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	if tangent.is_empty() or tangent.size() != arrays[Mesh.ARRAY_VERTEX].size() * 4:
		return false
	for i in range(0, tangent.size(), 4):
		var axis := Vector3(tangent[i], tangent[i+1], tangent[i+2])
		if not axis.is_finite() or axis.length_squared() < 0.5 or not is_equal_approx(absf(tangent[i+3]), 1.0):
			return false
	return true

func _capture(player: Replay, path: String) -> bool:
	player.command({"type":"wire", "value":false})
	player.command({"type":"reset"})
	player.yaw = 0.25
	player._orbit()
	player.draw_frame(mini(95, player.frames.size() / 2))
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	player.command({"type":"wire", "value":true})
	return image != null and not image.is_empty() and image.save_png(path) == OK
