@tool
extends SceneTree

# Non-destructive migration tool: converts all Maps/History/*.json (v3 presets)
# and characters/*/physics.json (v1 ragdolls) into MotionFlow v6 SSOT documents:
#   Content/StateMachines/<name>.st.json
#   Content/Layouts/<name>.layout.json
#   Content/Characters/<name>.character.json
#   Content/Ragdolls/<char>.ragdoll.json
#   Content/migration_map.json
# Preserves 100% of existing Maps/History/*.json untouched.

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")
const Codec := preload("res://runtime/motion_v6_codec.gd")

func _initialize() -> void:
	run.call_deferred()

func _write_utf8_no_bom(res_path: String, text: String) -> void:
	var abs_p := ProjectSettings.globalize_path(res_path)
	DirAccess.make_dir_recursive_absolute(abs_p.get_base_dir())
	var f := FileAccess.open(abs_p, FileAccess.WRITE)
	if f:
		f.store_buffer(text.to_utf8_buffer())
		f.close()

func run() -> void:
	var ms_content := "res://Content"
	for sub in ["StateMachines", "Layouts", "Characters", "Ragdolls", "Clips"]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ms_content.path_join(sub)))

	# 1. Migrate characters/*/physics.json -> Content/Ragdolls/<Char>.ragdoll.json
	var ragdoll_ids := {}
	var chars_abs := ProjectSettings.globalize_path("res://characters")
	var rag_count := 0
	if DirAccess.dir_exists_absolute(chars_abs):
		var cdirs := Array(DirAccess.get_directories_at(chars_abs))
		cdirs.sort()
		for ch in cdirs:
			var chs: String = str(ch)
			var ppath := "res://characters/%s/physics.json" % chs
			if not FileAccess.file_exists(ppath):
				continue
			var v1 = JSON.parse_string(FileAccess.get_file_as_string(ppath))
			if not v1 is Dictionary:
				continue
			var rid: String = "ragdoll_" + chs.to_lower()
			var rdoc := Codec.physics_v1_to_v6_ragdoll(v1, rid, chs + " Ragdoll", "sk_" + chs.to_lower())
			var vr := Codec.validate_ragdoll(rdoc)
			if not vr.ok:
				printerr("Ragdoll validation failed for %s: %s" % [chs, str(vr)])
				quit(1)
				return
			_write_utf8_no_bom("res://Content/Ragdolls/%s.ragdoll.json" % chs, Codec.stringify_canonical(rdoc))
			ragdoll_ids[chs] = rid
			rag_count += 1

	# 2. Migrate all Maps/History/*.json -> ST + Layout + Character + migration_map.json
	var hist_abs := ProjectSettings.globalize_path(History.DIR)
	var files := []
	for fn in DirAccess.get_files_at(hist_abs):
		if fn.ends_with(".json"):
			files.append(fn)
	files.sort()

	var seen_ids := {}
	var migration_map := {"version": 1, "entries": {}}
	var err_count := 0

	for fn_v in files:
		var fn: String = str(fn_v)
		var stem: String = fn.trim_suffix(".json")
		var w := Node3D.new()
		root.add_child(w)
		var b := Builder.new()
		var h := History.new()
		var rerr := h.read_file(fn)
		if rerr != "":
			printerr("Read error ", fn, ": ", rerr)
			err_count += 1
			w.queue_free()
			continue
		var run_speed_override := -1.0
		var rig_digest := ""
		for i in h.position:
			var entry: Dictionary = h.steps[i]
			var tool_id: String = str(entry.tool).trim_prefix("map_")
			var args: Dictionary = entry.arguments
			var ok := true
			match tool_id:
				"floor": b.add_floor(w)
				"lighting": b.add_light(w)
				"camera": b.add_camera(w)
				"character": ok = b.add_actor(w, str(args.asset))
				"graph": ok = b.edit_graph(args)
				"bind": ok = b.bind_motion(str(args.slot), str(args.clip))
				"rig":
					rig_digest = str(args.sha256)
					ok = b.set_rig(rig_digest)
				"speed":
					if is_instance_valid(b.actor):
						run_speed_override = float(args.value)
						b.actor.run_speed = run_speed_override
			if not ok:
				printerr("Replay step error %s [%d]: %s" % [fn, i, b.error])
				err_count += 1
				break

		if not is_instance_valid(b.actor):
			w.queue_free()
			continue

		var st_id := "st_" + stem.to_lower()
		var char_id := "char_" + stem.to_lower()
		if seen_ids.has(st_id) or seen_ids.has(char_id):
			printerr("Duplicate document id for ", fn)
			err_count += 1
			w.queue_free()
			continue
		seen_ids[st_id] = true
		seen_ids[char_id] = true

		var g: Dictionary = b.actor.graph.duplicate(true)
		var v6 := Codec.graph_to_v6_st_and_layout(g, st_id, stem)
		var st_doc: Dictionary = v6.st
		var layout_doc: Dictionary = v6.layout

		var asset_name := b.folder.get_file()
		var rag_ref = ragdoll_ids.get(asset_name, null)
		var char_doc := {
			"format": Codec.FORMAT_ID,
			"kind": "Character",
			"version": Codec.SCHEMA_VERSION,
			"id": char_id,
			"name": stem,
			"asset": asset_name,
			"skeleton": "sk_" + asset_name.to_lower(),
			"st": st_id,
			"bt": null,
			"ragdoll": rag_ref,
			"bindings": b.bindings.duplicate(true),
			"clips": {},
		}
		for slot_k in b.bindings:
			char_doc.clips[str(b.bindings[slot_k])] = str(b.bindings[slot_k])
		if g.has("script") and g.script is Dictionary and str(g.script.get("path", "")) != "":
			char_doc.script = str(g.script.path)
		if rig_digest != "":
			char_doc.rigDigest = rig_digest
		if run_speed_override > 0.0:
			char_doc.runSpeed = Codec._norm_float(run_speed_override)
		if g.has("bones") and not g.bones.is_empty():
			char_doc.bones = g.bones.duplicate(true)
		if g.has("rig") and not g.rig.is_empty():
			char_doc.rig = g.rig.duplicate(true)
		if g.has("attachments") and not g.attachments.is_empty():
			char_doc.attachments = g.attachments.duplicate(true)
		if g.has("animation_sets") and not g.animation_sets.is_empty():
			char_doc.animationSets = g.animation_sets.duplicate(true)
		if g.has("animation_bundles") and not g.animation_bundles.is_empty():
			char_doc.animationBundles = g.animation_bundles.duplicate(true)
		if str(g.get("active_anim_set", "")) != "":
			char_doc.activeAnimSet = str(g.active_anim_set)
		if str(g.get("active_anim_bundle", "")) != "":
			char_doc.activeAnimBundle = str(g.active_anim_bundle)
		if g.has("viewers") and not g.viewers.is_empty():
			char_doc.viewers = g.viewers.duplicate(true)

		var vst := Codec.validate_st(st_doc)
		var vlay := Codec.validate_layout(layout_doc)
		var vch := Codec.validate_character(char_doc, {st_id: true}, {str(rag_ref): true} if rag_ref != null else {})
		if not vst.ok or not vlay.ok or not vch.ok:
			printerr("Validation failed for %s: st=%s lay=%s ch=%s" % [fn, str(vst), str(vlay), str(vch)])
			err_count += 1
			w.queue_free()
			continue

		var st_path := "res://Content/StateMachines/%s.st.json" % stem
		var lay_path := "res://Content/Layouts/%s.layout.json" % stem
		var ch_path := "res://Content/Characters/%s.character.json" % stem
		_write_utf8_no_bom(st_path, Codec.stringify_canonical(st_doc))
		_write_utf8_no_bom(lay_path, Codec.stringify_canonical(layout_doc))
		_write_utf8_no_bom(ch_path, Codec.stringify_canonical(char_doc))

		var idx_to_edge := {}
		var idx_k := 0
		for eid in st_doc.transitionOrder:
			idx_to_edge[str(idx_k)] = eid
			idx_k += 1
		migration_map.entries[fn] = {
			"st": st_path,
			"layout": lay_path,
			"character": ch_path,
			"stId": st_id,
			"charId": char_id,
			"ragdollId": rag_ref,
			"semanticHash": Codec.compute_semantic_hash(st_doc),
			"transitionIndexMap": idx_to_edge,
		}
		w.queue_free()

	_write_utf8_no_bom("res://Content/migration_map.json", Codec.stringify_canonical(migration_map))
	if err_count > 0:
		printerr("MIGRATE_TO_V6_FAILED errors=", err_count)
		quit(1)
		return
	print("MIGRATE_TO_V6_DONE count=%d ragdolls=%d" % [files.size(), rag_count])
	quit(0)
