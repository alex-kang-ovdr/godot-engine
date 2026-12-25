@tool
class_name MotionCooker
extends RefCounted

# Compiles MotionFlow v6 Text SSOT (Content/*) & split GLBs into Godot 4.8 native binaries:
#   - .cooked/Models/<Asset>/model.scn (Mesh + Skeleton only, AnimationPlayer stripped)
#   - .cooked/Anims/<Asset>/<bundle>.anim.res (AnimationLibrary with Animation.compress(8192, 60, 4.0) + RSCC zstd)
#   - Content/Clips/<Asset>.clips.json (Text manifest of all clip durations, bundles, track counts, cooked sizes)
#   - .cooked/StateMachines/<id>.st.res
#   - .cooked/Ragdolls/<id>.ragdoll.res
#   - .cooked/Characters/<id>.character.res
#   - .cooked/deploy_manifest.res

const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const StDataRes = preload("res://addons/motion_studio/runtime/motion_state_machine_data.gd")
const CharDataRes = preload("res://addons/motion_studio/runtime/motion_character_data.gd")
const RagdollDataRes = preload("res://addons/motion_studio/runtime/motion_ragdoll_data.gd")
const DeployManifestRes = preload("res://addons/motion_studio/runtime/motion_deploy_manifest.gd")

const COOK_ROOT := "res://.cooked"
const CONTENT_ROOT := "res://Content"
const CACHE_PATH := "res://.cooked/.cook_cache.json"

static func _write_utf8(res_path: String, text: String) -> void:
	var abs_p := ProjectSettings.globalize_path(res_path)
	DirAccess.make_dir_recursive_absolute(abs_p.get_base_dir())
	var f := FileAccess.open(abs_p, FileAccess.WRITE)
	if f:
		f.store_buffer(text.to_utf8_buffer())
		f.close()

static func _load_json_checked(res_path: String) -> Dictionary:
	var abs_p := ProjectSettings.globalize_path(res_path)
	if not FileAccess.file_exists(abs_p):
		return {"ok": false, "error": "missing file: " + res_path}
	var bytes := FileAccess.get_file_as_bytes(abs_p)
	var vr := Codec.validate_raw_bytes(bytes)
	if not vr.ok:
		return {"ok": false, "error": "%s: %s" % [res_path, str(vr.error)]}
	return {"ok": true, "data": vr.data, "bytes": bytes}

static func _load_clip_bundle_rules(asset_name: String) -> Dictionary:
	var res_p := "%s/Clips/%s.bundles.json" % [CONTENT_ROOT, asset_name]
	var abs_p := ProjectSettings.globalize_path(res_p)
	if not FileAccess.file_exists(abs_p):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(abs_p))
	return parsed if parsed is Dictionary else {}

static func _classify_clip_bundle(clip_name: String, bundle_rules: Dictionary) -> String:
	if bundle_rules.is_empty():
		return "default"
	var low := clip_name.to_lower()
	for bname_raw in bundle_rules:
		var bname := str(bname_raw)
		if bname == "_default":
			continue
		var kws: Variant = bundle_rules[bname_raw]
		if kws is Array:
			for kw in kws:
				var kw_s := str(kw).to_lower()
				if kw_s != "" and kw_s in low:
					return bname
	return str(bundle_rules.get("_default", "base"))

static func _remap_clip_tracks_to_character(root_node: Node3D, src_player: AnimationPlayer, anim: Animation) -> Animation:
	var dup: Animation = anim.duplicate(true)
	var anim_root := src_player.get_node(src_player.root_node)
	for i in dup.get_track_count():
		var tp := dup.track_get_path(i)
		var target := anim_root.get_node_or_null(NodePath(tp.get_concatenated_names()))
		if target:
			var rel := str(root_node.get_path_to(target))
			var sub := (":" + str(tp.get_concatenated_subnames())) if tp.get_subname_count() > 0 else ""
			# Relocate paths relative to Character root where model is mounted at "Model"
			dup.track_set_path(i, NodePath(("Model" if rel == "." else "Model/" + rel) + sub))
	return dup

static func _cook_asset_glb(asset_name: String, glb_res_path: String) -> Dictionary:
	var abs_glb := ProjectSettings.globalize_path(glb_res_path)
	var raw_bytes := FileAccess.get_file_as_bytes(abs_glb)
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var perr := doc.append_from_buffer(raw_bytes, "", st)
	if perr != OK:
		return {"ok": false, "error": "GLTF parse failed for %s: %d" % [asset_name, perr]}
	var scene := doc.generate_scene(st)
	if scene == null:
		return {"ok": false, "error": "GLTF generate_scene failed for " + asset_name}

	var players := scene.find_children("*", "AnimationPlayer", true, false)
	var skels := scene.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty() or players.is_empty():
		scene.free()
		return {"ok": false, "error": "GLB missing Skeleton3D or AnimationPlayer: " + asset_name}

	var ap: AnimationPlayer = players[0]
	var libs_out := {} # bundle_name -> AnimationLibrary
	var clip_manifest := {}
	var clip_to_bundle := {}
	var bundle_rules := _load_clip_bundle_rules(asset_name)

	for cname_raw in ap.get_animation_list():
		var cname := str(cname_raw)
		if cname == "RESET":
			continue
		var anim := _remap_clip_tracks_to_character(scene, ap, ap.get_animation(cname))
		var bname := _classify_clip_bundle(cname, bundle_rules)
		if not libs_out.has(bname):
			libs_out[bname] = AnimationLibrary.new()
		if anim.length > 0.05 and anim.get_track_count() > 0:
			anim.compress(8192, 60, 4.0)
		libs_out[bname].add_animation(cname, anim)
		clip_to_bundle[cname] = bname
		clip_manifest[cname] = {
			"durationMs": maxi(1, int(roundi(anim.length * 1000.0))),
			"loop": anim.loop_mode != Animation.LOOP_NONE,
			"bundle": bname,
			"tracks": anim.get_track_count(),
		}

	# Strip AnimationPlayer before saving clean model.scn
	for old_ap in players:
		if old_ap.get_parent():
			old_ap.get_parent().remove_child(old_ap)
		old_ap.free()

	scene.name = "Model"
	scene.owner = null
	for ch in scene.find_children("*", "", true, false):
		ch.owner = scene

	var model_res := "%s/Models/%s/model.scn" % [COOK_ROOT, asset_name]
	var model_abs := ProjectSettings.globalize_path(model_res)
	DirAccess.make_dir_recursive_absolute(model_abs.get_base_dir())
	var ps := PackedScene.new()
	var pack_err := ps.pack(scene)
	scene.free()
	if pack_err != OK:
		return {"ok": false, "error": "PackedScene.pack failed for %s: %d" % [asset_name, pack_err]}
	var save_m_err := ResourceSaver.save(ps, model_res, ResourceSaver.FLAG_COMPRESS)
	if save_m_err != OK:
		return {"ok": false, "error": "ResourceSaver model.scn failed for %s: %d" % [asset_name, save_m_err]}
	var model_bytes := FileAccess.get_file_as_bytes(model_abs).size()

	var bundle_paths := {}
	var anims_total_bytes := 0
	var b_summary := {}
	for bname in libs_out:
		var anim_res := "%s/Anims/%s/%s.anim.res" % [COOK_ROOT, asset_name, bname]
		var anim_abs := ProjectSettings.globalize_path(anim_res)
		DirAccess.make_dir_recursive_absolute(anim_abs.get_base_dir())
		var lib: AnimationLibrary = libs_out[bname]
		var save_a_err := ResourceSaver.save(lib, anim_res, ResourceSaver.FLAG_COMPRESS)
		if save_a_err != OK:
			return {"ok": false, "error": "ResourceSaver anim.res failed for %s/%s: %d" % [asset_name, bname, save_a_err]}
		var b_bytes := FileAccess.get_file_as_bytes(anim_abs).size()
		anims_total_bytes += b_bytes
		bundle_paths[bname] = anim_res
		b_summary[bname] = {
			"resource": anim_res,
			"clipCount": lib.get_animation_list().size(),
			"compressedBytes": b_bytes,
		}
		for cn in lib.get_animation_list():
			var cns := str(cn)
			if clip_manifest.has(cns):
				clip_manifest[cns].compressedBytes = int(roundi(float(b_bytes) / maxf(1.0, float(lib.get_animation_list().size()))))

	var clips_doc := {
		"format": Codec.FORMAT_ID,
		"kind": "Clips",
		"version": Codec.SCHEMA_VERSION,
		"characterId": asset_name,
		"modelScene": model_res,
		"rawGlbBytes": raw_bytes.size(),
		"cookedModelBytes": model_bytes,
		"bundles": b_summary,
		"clips": clip_manifest,
	}
	_write_utf8("%s/Clips/%s.clips.json" % [CONTENT_ROOT, asset_name], Codec.stringify_canonical(clips_doc))

	return {
		"ok": true,
		"model_scene": model_res,
		"bundle_paths": bundle_paths,
		"clip_to_bundle": clip_to_bundle,
		"clip_manifest": clip_manifest,
		"raw_bytes": raw_bytes.size(),
		"model_bytes": model_bytes,
		"anims_bytes": anims_total_bytes,
	}

static func _load_cook_cache() -> Dictionary:
	var abs_p := ProjectSettings.globalize_path(CACHE_PATH)
	if not FileAccess.file_exists(abs_p):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(abs_p))
	return parsed if parsed is Dictionary else {}

static func _save_cook_cache(cache: Dictionary) -> void:
	_write_utf8(CACHE_PATH, JSON.stringify(cache, "  ", true))

static func _asset_outputs_exist(ca: Dictionary, asset_name: String) -> bool:
	if not FileAccess.file_exists(ProjectSettings.globalize_path(str(ca.get("model_scene", "")))):
		return false
	if not FileAccess.file_exists(ProjectSettings.globalize_path("%s/Clips/%s.clips.json" % [CONTENT_ROOT, asset_name])):
		return false
	var bp: Dictionary = ca.get("bundle_paths", {})
	for k in bp:
		if not FileAccess.file_exists(ProjectSettings.globalize_path(str(bp[k]))):
			return false
	return not bp.is_empty()

static func cook_all() -> Dictionary:
	return cook_changed(true, [])

static func cook_changed(force: bool = false, filter_ids: Array = []) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var stats := {"raw_glb_bytes": 0, "cooked_models_bytes": 0, "cooked_anims_bytes": 0, "cooked_meta_bytes": 0}
	var errors: Array[String] = []
	var prev_cache := {} if force else _load_cook_cache()
	var prev_assets: Dictionary = prev_cache.get("assets", {})
	var prev_ragdolls: Dictionary = prev_cache.get("ragdolls", {})
	var prev_chars: Dictionary = prev_cache.get("characters", {})
	var next_assets := {}
	var next_ragdolls := {}
	var next_chars := {}
	var cooked_assets := {}
	var asset_shas := {}
	var reused_assets := 0
	var cooked_asset_cnt := 0
	var reused_ragdolls := 0
	var reused_chars := 0
	var cooked_char_cnt := 0

	# 1. Incremental GLB -> model.scn + *.anim.res + Clips/*.clips.json
	var local_abs := ProjectSettings.globalize_path("res://.local-assets")
	if DirAccess.dir_exists_absolute(local_abs):
		var dirs := Array(DirAccess.get_directories_at(local_abs))
		dirs.sort()
		for d_v in dirs:
			var dname := str(d_v)
			if dname.begins_with("_"):
				continue
			var glb_res := "res://.local-assets/%s/rig.glb" % dname
			var glb_abs := ProjectSettings.globalize_path(glb_res)
			if not FileAccess.file_exists(glb_abs):
				continue
			var glb_sha := Codec.compute_sha256_bytes(FileAccess.get_file_as_bytes(glb_abs))
			asset_shas[dname] = glb_sha
			var cached_a: Dictionary = prev_assets.get(dname, {})
			if not force and str(cached_a.get("glb_sha", "")) == glb_sha and _asset_outputs_exist(cached_a, dname):
				var clips_res := _load_json_checked("%s/Clips/%s.clips.json" % [CONTENT_ROOT, dname])
				if clips_res.ok:
					var clips_meta: Dictionary = clips_res.data
					var reused := cached_a.duplicate(true)
					reused["clip_manifest"] = clips_meta.get("clips", {})
					cooked_assets[dname] = reused
					next_assets[dname] = cached_a.duplicate(true)
					stats.raw_glb_bytes += int(cached_a.get("raw_bytes", 0))
					stats.cooked_models_bytes += int(cached_a.get("model_bytes", 0))
					stats.cooked_anims_bytes += int(cached_a.get("anims_bytes", 0))
					reused_assets += 1
					continue
			var ca := _cook_asset_glb(dname, glb_res)
			if not ca.ok:
				errors.append(str(ca.error))
				continue
			cooked_assets[dname] = ca
			cooked_asset_cnt += 1
			next_assets[dname] = {
				"glb_sha": glb_sha,
				"model_scene": ca.model_scene,
				"bundle_paths": ca.bundle_paths,
				"clip_to_bundle": ca.clip_to_bundle,
				"raw_bytes": int(ca.raw_bytes),
				"model_bytes": int(ca.model_bytes),
				"anims_bytes": int(ca.anims_bytes),
			}
			stats.raw_glb_bytes += int(ca.raw_bytes)
			stats.cooked_models_bytes += int(ca.model_bytes)
			stats.cooked_anims_bytes += int(ca.anims_bytes)

	# 2. Load & validate all v6 Ragdolls -> .cooked/Ragdolls/<id>.ragdoll.res
	var ragdoll_docs := {}
	var ragdoll_res_paths := {}
	var ragdoll_shas := {}
	var rag_dir := ProjectSettings.globalize_path(CONTENT_ROOT.path_join("Ragdolls"))
	if DirAccess.dir_exists_absolute(rag_dir):
		var rfiles := Array(DirAccess.get_files_at(rag_dir))
		rfiles.sort()
		for rf_v in rfiles:
			var rf := str(rf_v)
			if not rf.ends_with(".ragdoll.json"):
				continue
			var loaded := _load_json_checked(CONTENT_ROOT.path_join("Ragdolls").path_join(rf))
			if not loaded.ok:
				errors.append(str(loaded.error))
				continue
			var rd: Dictionary = loaded.data
			var vr := Codec.validate_ragdoll(rd)
			if not vr.ok:
				errors.append("%s: %s" % [rf, str(vr.syntax_errors + vr.semantic_errors)])
				continue
			var rid := str(rd.id)
			if ragdoll_docs.has(rid):
				errors.append("Duplicate ragdoll id: " + rid)
				continue
			ragdoll_docs[rid] = rd
			var rsha := Codec.compute_sha256_bytes(loaded.bytes)
			ragdoll_shas[rid] = rsha
			var out_res := "%s/Ragdolls/%s.ragdoll.res" % [COOK_ROOT, rid]
			var out_abs := ProjectSettings.globalize_path(out_res)
			var cr_prev: Dictionary = prev_ragdolls.get(rid, {})
			if not force and str(cr_prev.get("sha", "")) == rsha and FileAccess.file_exists(out_abs):
				reused_ragdolls += 1
			else:
				var res_obj := RagdollDataRes.new()
				res_obj.compile_from_v6(rd)
				DirAccess.make_dir_recursive_absolute(out_abs.get_base_dir())
				ResourceSaver.save(res_obj, out_res, ResourceSaver.FLAG_COMPRESS)
			ragdoll_res_paths[rid] = out_res
			next_ragdolls[rid] = {"sha": rsha, "res_path": out_res}
			stats.cooked_meta_bytes += FileAccess.get_file_as_bytes(out_abs).size()

	# 3. Load & validate all v6 StateMachines
	var st_docs := {}
	var st_dir := ProjectSettings.globalize_path(CONTENT_ROOT.path_join("StateMachines"))
	if DirAccess.dir_exists_absolute(st_dir):
		var sfiles := Array(DirAccess.get_files_at(st_dir))
		sfiles.sort()
		for sf_v in sfiles:
			var sf := str(sf_v)
			if not sf.ends_with(".st.json"):
				continue
			var loaded := _load_json_checked(CONTENT_ROOT.path_join("StateMachines").path_join(sf))
			if not loaded.ok:
				errors.append(str(loaded.error))
				continue
			var sd: Dictionary = loaded.data
			var sid := str(sd.id)
			if st_docs.has(sid):
				errors.append("Duplicate ST id: " + sid)
				continue
			st_docs[sid] = {"doc": sd, "file": sf, "bytes": loaded.bytes}

	# 4. Incremental Characters + ST compilation
	var manifest_entries := {}
	var ch_dir := ProjectSettings.globalize_path(CONTENT_ROOT.path_join("Characters"))
	if DirAccess.dir_exists_absolute(ch_dir):
		var cfiles := Array(DirAccess.get_files_at(ch_dir))
		cfiles.sort()
		for cf_v in cfiles:
			var cf := str(cf_v)
			if not cf.ends_with(".character.json"):
				continue
			var stem := cf.trim_suffix(".character.json")
			var loaded := _load_json_checked(CONTENT_ROOT.path_join("Characters").path_join(cf))
			if not loaded.ok:
				errors.append(str(loaded.error))
				continue
			var cd: Dictionary = loaded.data
			var cid := str(cd.id)
			var st_ref := str(cd.st)
			var asset_name := str(cd.get("asset", ""))
			var rag_ref = cd.get("ragdoll", null)
			var rag_key := str(rag_ref) if rag_ref != null else ""
			var st_entry: Dictionary = st_docs.get(st_ref, {})
			var st_bytes: PackedByteArray = st_entry.get("bytes", PackedByteArray())
			var sc_path := str(cd.get("script", st_entry.get("doc", {}).get("script", {}).get("path", "")))
			var sc_abs := ProjectSettings.globalize_path(sc_path) if sc_path != "" else ""
			var sc_sha := Codec.compute_sha256_bytes(FileAccess.get_file_as_bytes(sc_abs)) if (sc_abs != "" and FileAccess.file_exists(sc_abs)) else ""
			var comp_sha := Codec.compute_sha256_bytes(
				loaded.bytes + st_bytes + (sc_sha + "|" + str(asset_shas.get(asset_name, "")) + "|" + str(ragdoll_shas.get(rag_key, ""))).to_utf8_buffer()
			)
			var st_res_path := "%s/StateMachines/%s.st.res" % [COOK_ROOT, cid]
			var ch_res_path := "%s/Characters/%s.character.res" % [COOK_ROOT, cid]
			var st_abs := ProjectSettings.globalize_path(st_res_path)
			var ch_abs := ProjectSettings.globalize_path(ch_res_path)
			var cc_prev: Dictionary = prev_chars.get(cid, {})
			var match_filter := filter_ids.is_empty() or (stem in filter_ids) or (cid in filter_ids)

			if not force and ((not match_filter) or str(cc_prev.get("sha", "")) == comp_sha) and FileAccess.file_exists(st_abs) and FileAccess.file_exists(ch_abs) and cc_prev.has("manifest_entry"):
				reused_chars += 1
				manifest_entries[cid] = cc_prev["manifest_entry"].duplicate(true)
				next_chars[cid] = cc_prev.duplicate(true)
				stats.cooked_meta_bytes += FileAccess.get_file_as_bytes(st_abs).size() + FileAccess.get_file_as_bytes(ch_abs).size()
				continue

			var vc := Codec.validate_character(cd, st_docs, ragdoll_docs)
			if not vc.ok:
				errors.append("%s: %s" % [cf, str(vc.syntax_errors + vc.semantic_errors)])
				continue
			var sd: Dictionary = st_entry.doc
			var ca: Dictionary = cooked_assets.get(asset_name, {})
			var avail_clips: Dictionary = ca.get("clip_manifest", {})
			var vst := Codec.validate_st(sd, avail_clips)
			if not vst.ok:
				errors.append("%s (%s): %s" % [cf, st_ref, str(vst.syntax_errors + vst.semantic_errors)])
				continue
			var sc_errs := Codec.validate_script_contract(sd, str(cd.get("script", "")), cd)
			if not sc_errs.is_empty():
				errors.append("%s script contract: %s" % [cf, "; ".join(sc_errs)])
				continue

			var st_res := StDataRes.new()
			st_res.compile_from_v6(sd, cd)
			DirAccess.make_dir_recursive_absolute(st_abs.get_base_dir())
			ResourceSaver.save(st_res, st_res_path, ResourceSaver.FLAG_COMPRESS)
			stats.cooked_meta_bytes += FileAccess.get_file_as_bytes(st_abs).size()

			var rag_res_path := str(ragdoll_res_paths.get(rag_key, "")) if rag_key != "" else ""
			var ch_res := CharDataRes.new()
			ch_res.character_id = cid
			ch_res.character_name = str(cd.get("name", cid))
			ch_res.asset_name = asset_name
			ch_res.skeleton_id = str(cd.get("skeleton", ""))
			ch_res.model_scene_path = str(ca.get("model_scene", ""))
			ch_res.st_data_path = st_res_path
			ch_res.ragdoll_data_path = rag_res_path
			ch_res.script_path = sc_path
			ch_res.semantic_hash = Codec.compute_semantic_hash(cd)
			ch_res.run_speed_override = float(cd.get("runSpeed", -1.0))
			ch_res.clip_bundle_paths = ca.get("bundle_paths", {}).duplicate(true)
			ch_res.clip_to_bundle = ca.get("clip_to_bundle", {}).duplicate(true)
			ch_res.clip_bindings = cd.get("bindings", {}).duplicate(true)
			ch_res.bone_map = cd.get("bones", {}).duplicate(true)
			ch_res.rig_modifiers = cd.get("rig", {}).duplicate(true)
			var raw_att = cd.get("attachments", {})
			ch_res.attachments = raw_att.duplicate(true) if raw_att is Dictionary else {}
			ch_res.animation_sets = cd.get("animationSets", {}).duplicate(true)
			ch_res.animation_bundles = cd.get("animationBundles", {}).duplicate(true)
			ch_res.active_anim_set = str(cd.get("activeAnimSet", ""))
			ch_res.active_anim_bundle = str(cd.get("activeAnimBundle", ""))
			ch_res.viewers = cd.get("viewers", {}).duplicate(true)
			ch_res.rig_digest = str(cd.get("rigDigest", ""))

			DirAccess.make_dir_recursive_absolute(ch_abs.get_base_dir())
			ResourceSaver.save(ch_res, ch_res_path, ResourceSaver.FLAG_COMPRESS)
			stats.cooked_meta_bytes += FileAccess.get_file_as_bytes(ch_abs).size()

			var ment := {
				"character_res": ch_res_path,
				"st_res": st_res_path,
				"ragdoll_res": rag_res_path,
				"model_scn": ch_res.model_scene_path,
				"bundle_res": ch_res.clip_bundle_paths,
				"asset": asset_name,
				"semantic_hash": st_res.semantic_hash,
			}
			manifest_entries[cid] = ment
			next_chars[cid] = {"sha": comp_sha, "manifest_entry": ment}
			cooked_char_cnt += 1

	var manifest := DeployManifestRes.new()
	manifest.cooked_at_iso = Time.get_datetime_string_from_system(true)
	manifest.entries = manifest_entries
	manifest.asset_stats = stats
	ResourceSaver.save(manifest, COOK_ROOT.path_join("deploy_manifest.res"), ResourceSaver.FLAG_COMPRESS)
	_save_cook_cache({"version": 1, "assets": next_assets, "ragdolls": next_ragdolls, "characters": next_chars})
	var elapsed_ms := Time.get_ticks_msec() - t0
	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"asset_count": cooked_assets.size(),
		"ragdoll_count": ragdoll_res_paths.size(),
		"character_count": manifest_entries.size(),
		"reused_assets": reused_assets,
		"cooked_assets": cooked_asset_cnt,
		"reused_ragdolls": reused_ragdolls,
		"reused_characters": reused_chars,
		"cooked_characters": cooked_char_cnt,
		"elapsed_ms": elapsed_ms,
		"stats": stats,
	}
