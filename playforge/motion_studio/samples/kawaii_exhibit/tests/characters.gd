extends SceneTree

const Subject := preload("../demo/subject.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var tested := 0
	for base in OS.get_cmdline_user_args():
		var found := 0
		for folder in DirAccess.get_directories_at(base):
			var directory := base.path_join(folder)
			for file in DirAccess.get_files_at(directory):
				if file.get_extension().to_lower() != "glb": continue
				var path := directory.path_join(file)
				var subject := Subject.new()
				root.add_child(subject)
				var error := subject.load_character(path)
				if not error.is_empty():
					printerr("FAIL ", path, " ", error)
					quit(1)
					return
				var mod := subject.modifier
				var embedded := Subject.Profile.new()
				if Subject.Codec.extract_glb_json(path).get("extras", {}).has("kawaiiPhysicsChains"):
					assert(embedded.read(path))
					assert(embedded.chains().size() == mod.get_chain_count())
					assert(embedded.chains()[0].root_bone == mod.modifier_specs[0].root_bone)
				var info := mod.get_debug_chain_info()
				var max_motion := 0.0
				var max_error := 0.0
				var worst := ""
				for frame in 60:
					subject.advance()
					for chain in mod._chains:
						for bone in chain.bones:
							assert(bone.location.is_finite())
							if bone.parent_idx < 0: continue
							var segment: float = bone.location.distance_to(chain.bones[bone.parent_idx].location)
							if absf(segment - bone.length_from_parent) > max_error:
								max_error = absf(segment - bone.length_from_parent)
								worst = "frame=%d bone=%d actual=%.7f expected=%.7f" % [frame, bone.bone_idx, segment, bone.length_from_parent]
							if not bone.is_dummy:
								max_motion = maxf(max_motion, bone.location.distance_to(bone.pose_location))
				if mod.get_chain_count() < 1 or max_error >= 0.0001 or max_motion <= 0.00001:
					printerr("FAIL ", folder, " ", worst, " chains=", mod.get_chain_count(), " bones=", mod.get_total_simulated_bones(),
						" motion=", max_motion, " error=", max_error, " sync=", info.sync_links.size(), " clip=", subject.clip)
					quit(1)
					return
				var tip: Vector3 = mod._chains[0].bones[-1].location
				subject.restart()
				for frame in 60:
					subject.advance()
				assert(tip.distance_to(mod._chains[0].bones[-1].location) < 0.00001)
				print("PASS ", folder, " clip=", subject.clip, " chains=", mod.get_chain_count(),
					" bones=", mod.get_total_simulated_bones(), " links=", info.constraint_links.size(),
					" sync=", info.sync_links.size(), " displacement_m=%.6f length_error_m=%.9f" % [max_motion, max_error])
				subject.free()
				tested += 1
				found += 1
		if found == 0:
			printerr("No GLB samples in ", base)
			quit(1)
			return
	print("PASS skinned characters=", tested)
	quit(0 if tested > 0 else 1)
