extends SceneTree

const Replay = preload("replay.gd")

func _initialize() -> void:
	_verify.call_deferred()

func _verify() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Expected a replay directory")
		quit(1)
		return
	var player := Replay.new()
	root.add_child(player)
	player.command({"type":"wire","value":true})
	for id in Replay.IDS:
		var header: Dictionary = bytes_to_var(FileAccess.get_file_as_bytes(args[0].path_join(id + ".bin")))
		player.bind_model(header)
		for alpha in [false,true]:
			player.command({"type":"alpha", "value":alpha})
			for card in player.cards:
				if (card.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED) != alpha:
					quit(1)
					return
		for clip in 3:
			var file := args[0].path_join("%s-%d.bin" % [id,clip])
			var data: Dictionary = bytes_to_var(FileAccess.get_file_as_bytes(file))
			player.frames = data.frames
			var n := player.frames.size()
			if n != (180 if clip == 2 else 240) or player.frames[0].us != 0:
				quit(1)
				return
			for f in [0,n/2,n-1]:
				player.draw_frame(f)
				if player.shown != f or not player.wire.mesh or (f != 0 and player.frames[f].us <= 0):
					quit(1)
					return
				for section in player.dynamic:
					if not section.node.mesh.get_aabb().is_finite():
						quit(1)
						return
			await process_frame
		print("PASS ",id," bones=",player.rig.get_bone_count()," cards=",player.cards.size()," wire=",player.edges.size()/2)
	quit()
