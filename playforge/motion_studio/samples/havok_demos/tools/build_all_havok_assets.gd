@tool
extends SceneTree

# Builds ALL 17 official Havok ToolAssets character GLBs in:
#   playforge/motion_studio/.local-assets/<Char>/rig.glb
# and generates v1 ragdoll profiles in:
#   playforge/motion_studio/characters/<Char>/physics.json
# using BOTH playforge/animation_studio .res bundles and
# playforge/motion_studio/.local-assets/_extracted_clips/*.json.
#
# Preserves 100% of existing Hero, Ninja, Soldier clip names & scales.
#
# Run with:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../playforge/animation_studio -s ../motion_studio/tools/build_all_havok_assets.gd

func _ms_root() -> String:
	return ProjectSettings.globalize_path("res://").path_join("../motion_studio").simplify_path()

func _load_res_clips(res_paths: Array) -> Dictionary:
	var out: Dictionary = {}
	for p in res_paths:
		if not FileAccess.file_exists(p):
			continue
		var r = ResourceLoader.load(p)
		if r == null or not r.has_method("to_motion_dict"):
			continue
		var md: Dictionary = r.call("to_motion_dict")
		var clips: Dictionary = md.get("clips", {})
		for k in clips:
			var kl := str(k).to_lower()
			if not out.has(kl):
				out[kl] = {"kind": "res", "clip": clips[k]}
	return out

func _load_extracted_json(fam_id: String) -> Dictionary:
	var path := _ms_root().path_join(".local-assets/_extracted_clips").path_join(fam_id + ".json")
	if not FileAccess.file_exists(path):
		push_warning("Missing extracted clip json: " + path)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		return {}
	var out := {}
	var cmap: Dictionary = parsed.get("clips", {})
	for k in cmap:
		out[str(k).to_lower()] = {"kind": "json", "clip": cmap[k]}
	return out

func _merge_pools(pools: Array) -> Dictionary:
	var merged := {}
	for p in pools:
		for k in p:
			if not merged.has(k):
				merged[k] = p[k]
	return merged

func _pick_clip(pool: Dictionary, candidates: Array) -> Dictionary:
	for c in candidates:
		var cl := str(c).to_lower()
		if pool.has(cl):
			return pool[cl]
	for c in candidates:
		var sub := str(c).to_lower()
		for k in pool.keys():
			if sub in str(k):
				return pool[k]
	if not pool.is_empty():
		return pool[pool.keys()[0]]
	return {}

func _norm_bone(bn: String) -> String:
	var s := bn.strip_edges().to_lower()
	for pfx in ["orc_character_", "orc_", "character_"]:
		if s.begins_with(pfx):
			s = s.substr(pfx.length())
	return s.replace(" ", "").replace("_", "")

func _find_bone_smart(skel: Skeleton3D, bname: String) -> int:
	var idx := skel.find_bone(bname)
	if idx >= 0:
		return idx
	var target := _norm_bone(bname)
	for i in skel.get_bone_count():
		if _norm_bone(skel.get_bone_name(i)) == target:
			return i
	return -1

func _build_anim(entry: Dictionary, skel: Skeleton3D, node_prefix: String, loop_flag: bool, cross_rig: bool = false, pelvis_ratio: float = 1.0) -> Animation:
	var anim := Animation.new()
	if entry.is_empty():
		anim.length = 1.0
		anim.loop_mode = Animation.LOOP_LINEAR if loop_flag else Animation.LOOP_NONE
		return anim
	var kind: String = str(entry.get("kind", "res"))
	var clip: Dictionary = entry.get("clip", {})
	var dur := maxf(0.05, float(clip.get("duration", 1.0)))
	var fps := float(clip.get("fps", 60.0))
	if fps <= 0.1:
		fps = 60.0
	anim.length = dur
	anim.loop_mode = Animation.LOOP_LINEAR if loop_flag else Animation.LOOP_NONE

	var skel_bone_names := []
	var bones_count := skel.get_bone_count()
	for i in bones_count:
		skel_bone_names.append(skel.get_bone_name(i))

	if kind == "json":
		var tbn: Dictionary = clip.get("tracks_by_name", {})
		var seen := {}
		for raw_bname in tbn:
			var bname := str(raw_bname)
			var bi := -1
			if bname.begins_with("__idx_"):
				var idx_val := int(bname.trim_prefix("__idx_"))
				if idx_val >= 0 and idx_val < bones_count:
					bi = idx_val
			else:
				bi = skel.find_bone(bname) if not cross_rig else _find_bone_smart(skel, bname)
			if bi < 0 or bi >= bones_count or seen.has(bi):
				continue
			var keys: Array = tbn[raw_bname]
			if keys.is_empty():
				continue
			seen[bi] = true
			var bpath := NodePath(node_prefix + ":" + str(skel_bone_names[bi]))
			var pos_t := anim.add_track(Animation.TYPE_POSITION_3D)
			anim.track_set_path(pos_t, bpath)
			var rot_t := anim.add_track(Animation.TYPE_ROTATION_3D)
			anim.track_set_path(rot_t, bpath)
			var scl_t := anim.add_track(Animation.TYPE_SCALE_3D)
			anim.track_set_path(scl_t, bpath)
			var is_pelvis := ("pelvis" in str(skel_bone_names[bi]).to_lower()) or (skel.get_bone_parent(bi) <= 0)
			var rest_origin := skel.get_bone_rest(bi).origin
			for kv in keys:
				var t := clampf(float(kv.get("t", 0.0)), 0.0, dur)
				var v: Array = kv.get("v", [0,0,0, 0,0,0,1, 1,1,1])
				var pv := Vector3(float(v[0]), float(v[1]), float(v[2]))
				if cross_rig:
					pv = pv * pelvis_ratio if is_pelvis else rest_origin
				var qv := Quaternion(float(v[3]), float(v[4]), float(v[5]), float(v[6])).normalized()
				var sv := Vector3.ONE if cross_rig else Vector3(float(v[7]), float(v[8]), float(v[9]))
				anim.position_track_insert_key(pos_t, t, pv)
				anim.rotation_track_insert_key(rot_t, t, qv)
				anim.scale_track_insert_key(scl_t, t, sv)
		return anim

	# Legacy .res track format
	var seen_bones := {}
	for tr_raw in clip.get("tracks", []):
		if not tr_raw is Dictionary:
			continue
		var tr: Dictionary = tr_raw
		var bi := int(tr.get("bone", -1))
		if bi < 0 or bi >= bones_count:
			continue
		if seen_bones.has(bi):
			continue
		var keys: Array = tr.get("keys", [])
		if keys.is_empty():
			continue
		seen_bones[bi] = true
		var bpath := NodePath(node_prefix + ":" + str(skel_bone_names[bi]))
		var pos_t := anim.add_track(Animation.TYPE_POSITION_3D)
		anim.track_set_path(pos_t, bpath)
		var rot_t := anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(rot_t, bpath)
		var scl_t := anim.add_track(Animation.TYPE_SCALE_3D)
		anim.track_set_path(scl_t, bpath)
		var inv_fps := 1.0 / fps
		var is_pelvis := ("pelvis" in str(skel_bone_names[bi]).to_lower()) or (skel.get_bone_parent(bi) <= 0)
		var rest_origin := skel.get_bone_rest(bi).origin
		for ki in keys.size():
			var kv = keys[ki]
			var t := 0.0
			var pv := Vector3.ZERO
			var qv := Quaternion.IDENTITY
			var sv := Vector3.ONE
			if kv is Dictionary:
				t = float(kv.get("time", float(ki) * inv_fps))
				var ta: Array = kv.get("translation", [0.0, 0.0, 0.0])
				var ra: Array = kv.get("rotation", [0.0, 0.0, 0.0, 1.0])
				var sa: Array = kv.get("scale", [1.0, 1.0, 1.0])
				pv = Vector3(float(ta[0]), float(ta[1]), float(ta[2]))
				qv = Quaternion(float(ra[0]), float(ra[1]), float(ra[2]), float(ra[3])).normalized()
				sv = Vector3(float(sa[0]), float(sa[1]), float(sa[2]))
			elif kv is Array and kv.size() >= 7:
				t = float(ki) * inv_fps
				pv = Vector3(float(kv[0]), float(kv[1]), float(kv[2]))
				qv = Quaternion(float(kv[3]), float(kv[4]), float(kv[5]), float(kv[6])).normalized()
				if kv.size() >= 10:
					sv = Vector3(float(kv[7]), float(kv[8]), float(kv[9]))
			if cross_rig:
				pv = pv * pelvis_ratio if is_pelvis else rest_origin
				sv = Vector3.ONE
			t = clampf(t, 0.0, dur)
			anim.position_track_insert_key(pos_t, t, pv)
			anim.rotation_track_insert_key(rot_t, t, qv)
			anim.scale_track_insert_key(scl_t, t, sv)
	return anim

func _compute_bone_global(skel: Skeleton3D, idx: int, pos: PackedVector3Array, rot: Array, scl: PackedVector3Array, globals: Array, done: Array) -> Transform3D:
	if done[idx]:
		return globals[idx]
	var local_xf := Transform3D(Basis(rot[idx]) * Basis.from_scale(scl[idx]), pos[idx])
	var par := skel.get_bone_parent(idx)
	var xf := (_compute_bone_global(skel, par, pos, rot, scl, globals, done) * local_xf) if par >= 0 else local_xf
	globals[idx] = xf
	done[idx] = true
	return xf

func _sample_global_poses(skel: Skeleton3D, anim: Animation, t: float) -> Array:
	var n := skel.get_bone_count()
	var pos := PackedVector3Array()
	var rot := []
	var scl := PackedVector3Array()
	pos.resize(n)
	rot.resize(n)
	scl.resize(n)
	for i in n:
		var rest := skel.get_bone_rest(i)
		pos[i] = rest.origin
		rot[i] = rest.basis.orthonormalized().get_rotation_quaternion()
		scl[i] = rest.basis.get_scale()
	for ti in anim.get_track_count():
		var tp := str(anim.track_get_path(ti))
		var colon := tp.rfind(":")
		if colon < 0:
			continue
		var bi := skel.find_bone(tp.substr(colon + 1))
		if bi < 0:
			continue
		match anim.track_get_type(ti):
			Animation.TYPE_POSITION_3D:
				pos[bi] = anim.position_track_interpolate(ti, t)
			Animation.TYPE_ROTATION_3D:
				rot[bi] = anim.rotation_track_interpolate(ti, t).normalized()
			Animation.TYPE_SCALE_3D:
				scl[bi] = anim.scale_track_interpolate(ti, t)
	var globals := []
	globals.resize(n)
	var done := []
	done.resize(n)
	done.fill(false)
	for i in n:
		_compute_bone_global(skel, i, pos, rot, scl, globals, done)
	return globals

func _xf_to_ancestor(ancestor: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != ancestor:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf

func _measure_foot_min_y(export_root: Node3D, skel: Skeleton3D, anim: Animation, t: float, is_quadruped: bool = false) -> Dictionary:
	var globals := _sample_global_poses(skel, anim, t)
	var min_y := 1e9
	var sole_pad := 0.04
	var pelvis_idx := -1
	var skel_xf: Transform3D = _xf_to_ancestor(export_root, skel)
	for i in skel.get_bone_count():
		var bn := skel.get_bone_name(i).to_lower()
		if "pelvis" in bn and pelvis_idx < 0:
			pelvis_idx = i
		var is_foot := ("foot" in bn or "ankle" in bn or "toe" in bn) and not ("thigh" in bn or "calf" in bn)
		if is_quadruped and ("hand" in bn):
			is_foot = true
		if is_foot:
			var wy: float = (skel_xf * globals[i]).origin.y
			if wy < min_y:
				min_y = wy
				sole_pad = 0.015 if ("toe" in bn or "nub" in bn) else 0.055
	if pelvis_idx < 0 and skel.get_bone_count() > 0:
		pelvis_idx = 0
	if min_y > 1e8:
		for i in skel.get_bone_count():
			var wy: float = (skel_xf * globals[i]).origin.y
			if wy < min_y:
				min_y = wy
		sole_pad = 0.02
	return {"min_y": min_y, "sole_pad": sole_pad, "pelvis_idx": pelvis_idx}

func _ground_character_visual(asset_name: String, export_root: Node3D, imported: Node3D, skel: Skeleton3D, lib: AnimationLibrary, _cross_rigs: Dictionary) -> float:
	if asset_name in ["Hero", "Ninja", "Soldier"]:
		return 0.0
	if asset_name == "FlyingImp":
		imported.position.y = 0.45
		print("GROUNDED %-24s vis_y=+0.450 (hover)" % asset_name)
		return 0.45
	if asset_name == "HivequeenDischarger":
		imported.position.y = 0.55
		print("GROUNDED %-24s vis_y=+0.550 (prop)" % asset_name)
		return 0.55

	var is_quad := (asset_name == "SiegeFiend")
	var anim_names := lib.get_animation_list()
	if anim_names.is_empty():
		return 0.0
	var ref_name := "Idle"
	if not lib.has_animation(ref_name):
		for cand in ["Neutral", "Sing", "Walk", "CapeWalk"]:
			if lib.has_animation(cand):
				ref_name = cand
				break
		if not lib.has_animation(ref_name):
			ref_name = str(anim_names[0])

	var ref_anim: Animation = lib.get_animation(ref_name)
	var m0 := _measure_foot_min_y(export_root, skel, ref_anim, 0.0, is_quad)
	var m1 := _measure_foot_min_y(export_root, skel, ref_anim, ref_anim.length * 0.5, is_quad)
	var ref_min_y := minf(float(m0.min_y), float(m1.min_y))
	var pad := float(m0.sole_pad)
	var vis_y := pad - ref_min_y
	imported.position.y += vis_y

	# Calibrate cross-rig standing/locomotion clips whose foot floor deviates from target_foot_y (>15mm)
	var target_foot_y := pad
	for aname in anim_names:
		var sn := str(aname)
		if not bool(_cross_rigs.get(sn, false)):
			continue
		var low_sn := sn.to_lower()
		if "dive" in low_sn or "knockdown" in low_sn or "knockeddown" in low_sn or "getup" in low_sn or "standup" in low_sn or "fall" in low_sn or "die" in low_sn:
			continue
		var canim: Animation = lib.get_animation(sn)
		var cmin := 1e9
		for phase in [0.0, 0.25, 0.5, 0.75]:
			var cm := _measure_foot_min_y(export_root, skel, canim, canim.length * phase, is_quad)
			cmin = minf(cmin, float(cm.min_y))
		var dy := target_foot_y - cmin
		if absf(dy) > 0.015:
			# Priority: 1) Bip01 / Orc_Bip01 root, 2) pelvis, 3) lowest-hierarchy TYPE_POSITION_3D track
			var bip01_ti := -1
			var bip01_bi := -1
			var pelvis_ti := -1
			var pelvis_bi := -1
			var fallback_ti := -1
			var fallback_bi := 99999
			for ti in canim.get_track_count():
				if canim.track_get_type(ti) != Animation.TYPE_POSITION_3D:
					continue
				var tp := str(canim.track_get_path(ti))
				var bn := tp.substr(tp.rfind(":") + 1)
				var bi := skel.find_bone(bn)
				if bi < 0:
					continue
				var bnl := bn.to_lower()
				if bnl == "bip01" or bnl == "orc_bip01":
					bip01_ti = ti
					bip01_bi = bi
					break
				elif "pelvis" in bnl and pelvis_ti < 0:
					pelvis_ti = ti
					pelvis_bi = bi
				elif bi < fallback_bi:
					fallback_ti = ti
					fallback_bi = bi
			var best_ti := bip01_ti if bip01_ti >= 0 else (pelvis_ti if pelvis_ti >= 0 else fallback_ti)
			var best_bi := bip01_bi if bip01_bi >= 0 else (pelvis_bi if pelvis_bi >= 0 else fallback_bi)
			if best_ti >= 0 and best_bi >= 0:
				var par_idx := skel.get_bone_parent(best_bi)
				var skel_xf: Transform3D = _xf_to_ancestor(export_root, skel)
				var par_basis := skel.get_bone_global_rest(par_idx).basis if par_idx >= 0 else Basis.IDENTITY
				var world_to_local := (skel_xf.basis * par_basis).inverse()
				var local_delta: Vector3 = world_to_local * Vector3(0.0, dy, 0.0)
				for ki in canim.track_get_key_count(best_ti):
					canim.track_set_key_value(best_ti, ki, canim.track_get_key_value(best_ti, ki) + local_delta)
				var after_m := _measure_foot_min_y(export_root, skel, canim, 0.0, is_quad)
				print("CALIBRATED %s:%s bone=%s dy=%+.3f foot_y=%+.3f" % [asset_name, sn, skel.get_bone_name(best_bi), dy, float(after_m.min_y)])

	var final_m := _measure_foot_min_y(export_root, skel, ref_anim, 0.0, is_quad)
	skel.reset_bone_poses()
	skel.force_update_all_bone_transforms()
	print("GROUNDED %-24s ref=%-10s vis_y=%+.3f foot_y=%+.3f" % [asset_name, ref_name, vis_y, float(final_m.min_y)])
	return vis_y

func _export_character(asset_name: String, src_glb_res: String, clip_pool: Dictionary, clip_defs: Dictionary, loop_overrides: Dictionary, uniform_scale: float, cross_rigs: Dictionary = {}, pelvis_ratios: Dictionary = {}) -> float:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	st.use_named_skin_binds = true
	st.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	var err := doc.append_from_file(ProjectSettings.globalize_path(src_glb_res), st)
	if err != OK:
		push_error("Failed to open GLB: " + src_glb_res)
		return 0.0
	var imported := doc.generate_scene(st)
	if imported == null:
		push_error("Failed to generate scene: " + src_glb_res)
		return 0.0

	for old_ap in imported.find_children("*", "AnimationPlayer", true, false):
		old_ap.free()

	var skels := imported.find_children("*", "Skeleton3D", true, false)
	if skels.size() != 1:
		push_error("Expected 1 skeleton in " + src_glb_res + ", got " + str(skels.size()))
		imported.free()
		return 0.0
	var skel: Skeleton3D = skels[0]

	var export_root := Node3D.new()
	export_root.name = asset_name + "Asset"
	imported.name = "Visual"
	imported.rotation.y = PI
	imported.scale = Vector3.ONE * uniform_scale
	export_root.add_child(imported)
	imported.owner = export_root
	for ch in imported.find_children("*", "", true, false):
		ch.owner = export_root

	var skel_rel := str(export_root.get_path_to(skel))
	var ap := AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	export_root.add_child(ap)
	ap.owner = export_root
	ap.root_node = NodePath("..")
	var lib := AnimationLibrary.new()
	for target_clip_name in clip_defs:
		var cdict := _pick_clip(clip_pool, clip_defs[target_clip_name])
		var loop_flag: bool = bool(loop_overrides.get(target_clip_name, true))
		var is_cross: bool = bool(cross_rigs.get(target_clip_name, false))
		var p_ratio: float = float(pelvis_ratios.get(target_clip_name, 1.0))
		var anim := _build_anim(cdict, skel, skel_rel, loop_flag, is_cross, p_ratio)
		lib.add_animation(target_clip_name, anim)
	var grounded_y: float = _ground_character_visual(asset_name, export_root, imported, skel, lib, cross_rigs)
	ap.add_animation_library("", lib)

	var out_dir := _ms_root().path_join(".local-assets").path_join(asset_name)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var out_path := out_dir.path_join("rig.glb")

	var out_doc := GLTFDocument.new()
	var out_st := GLTFState.new()
	out_st.use_named_skin_binds = true
	if out_doc.append_from_scene(export_root, out_st) != OK:
		push_error("append_from_scene failed for " + asset_name)
		export_root.free()
		return grounded_y
	if out_doc.write_to_filesystem(out_st, out_path) != OK:
		push_error("write_to_filesystem failed for " + out_path)
		export_root.free()
		return grounded_y

	print("EXPORTED ", asset_name, " bones=", skel.get_bone_count(), " clips=", clip_defs.size(), " scale=", uniform_scale, " -> ", out_path)
	export_root.free()
	return grounded_y

func _arr7(xf: Transform3D) -> Array:
	var q := xf.basis.orthonormalized().get_rotation_quaternion().normalized()
	return [xf.origin.x, xf.origin.y, xf.origin.z, q.x, q.y, q.z, q.w]

func _build_physics_profile(asset_name: String, src_glb_res: String, uniform_scale: float, origin_bone: String, anchor_bone: String, face_axis: Array, body_specs: Array, joints_spec: Array, extra_exclusions: Array = [], vis_y: float = 0.0) -> void:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_file(ProjectSettings.globalize_path(src_glb_res), st)
	var sc := doc.generate_scene(st)
	var skel: Skeleton3D = sc.find_children("*", "Skeleton3D", true, false)[0]
	var char_to_skel := Transform3D(Basis(Vector3.UP, PI) * Basis.from_scale(Vector3.ONE * uniform_scale), Vector3(0.0, vis_y, 0.0))

	var world_poses := {}
	for spec in body_specs:
		var bn: String = spec.bone
		var idx := skel.find_bone(bn)
		if idx < 0:
			push_error("Missing bone in " + asset_name + ": " + bn)
			sc.free()
			return
		var gpose := char_to_skel * skel.get_bone_global_rest(idx)
		world_poses[bn] = Transform3D(gpose.basis.orthonormalized(), gpose.origin)

	var child_map := {}
	for js in joints_spec:
		var p_bn: String = js[0]
		var c_bn: String = js[1]
		if not child_map.has(p_bn):
			child_map[p_bn] = []
		child_map[p_bn].append(c_bn)

	var bodies := {}
	var anchor_y: float = world_poses[anchor_bone].origin.y
	if origin_bone != anchor_bone and skel.find_bone(origin_bone) >= 0:
		bodies[origin_bone] = {
			"simulated": false,
			"ccd": false,
			"gravity": false,
			"rest": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
			"principal": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
			"mass": 1.0,
			"linear_damping": 0.1,
			"angular_damping": 1.0,
			"friction": 0.5,
			"restitution": 0.0,
			"inertia": [0.05, 0.05, 0.05],
			"shapes": [{"type": "sphere", "radius": 0.05, "transform": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0]}],
		}
	for spec in body_specs:
		var bn: String = spec.bone
		var gpose: Transform3D = world_poses[bn]
		var r_cap: float = float(spec.radius)
		var h_cap: float = maxf(r_cap * 2.05, float(spec.height))
		var shape_xf := Transform3D.IDENTITY
		var ch_list: Array = child_map.get(bn, [])
		if bn != anchor_bone and ch_list.size() == 1:
			var c_xf: Transform3D = world_poses[ch_list[0]]
			var local_vec: Vector3 = gpose.affine_inverse() * c_xf.origin
			var seg_len: float = local_vec.length()
			if seg_len > 0.08:
				var dir := local_vec / seg_len
				var rot_q := Quaternion(Vector3.UP, dir)
				shape_xf = Transform3D(Basis(rot_q).orthonormalized(), local_vec * 0.5)
				h_cap = clampf(seg_len * 0.82, r_cap * 2.02, maxf(r_cap * 2.05, h_cap))
		bodies[bn] = {
			"simulated": true,
			"ccd": true,
			"gravity": true,
			"rest": _arr7(gpose),
			"principal": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
			"mass": float(spec.mass),
			"linear_damping": 0.1,
			"angular_damping": 2.0,
			"friction": 0.7,
			"restitution": 0.05,
			"inertia": [float(spec.inertia), float(spec.inertia), float(spec.inertia)],
			"shapes": [{
				"type": "cap",
				"radius": r_cap,
				"height": h_cap,
				"transform": _arr7(shape_xf),
			}],
		}

	var exclusions := []
	var seen_excl := {}
	for pair in extra_exclusions:
		if pair is Array and pair.size() == 2:
			var a := str(pair[0])
			var b := str(pair[1])
			var k := (a + "|" + b) if a < b else (b + "|" + a)
			if not seen_excl.has(k):
				seen_excl[k] = true
				exclusions.append([a, b])
	var joints := []
	for js in joints_spec:
		var p_bn: String = js[0]
		var c_bn: String = js[1]
		var deg_limit: float = float(js[2])
		var ek := (p_bn + "|" + c_bn) if p_bn < c_bn else (c_bn + "|" + p_bn)
		if not seen_excl.has(ek):
			seen_excl[ek] = true
			exclusions.append([p_bn, c_bn])
		var p_xf: Transform3D = world_poses[p_bn]
		var c_xf: Transform3D = world_poses[c_bn]
		var joint_world := Transform3D(p_xf.basis, c_xf.origin)
		var frame_p := p_xf.affine_inverse() * joint_world
		var frame_c := c_xf.affine_inverse() * joint_world
		var axes := []
		for _ax in 3:
			axes.append({
				"motion": "limited",
				"degrees": deg_limit,
				"stiffness": 18.0,
				"damping": 2.5,
				"position_drive": true,
				"velocity_drive": false,
				"soft": true,
			})
		joints.append({
			"parent": p_bn,
			"child": c_bn,
			"parent_frame": _arr7(frame_p),
			"child_frame": _arr7(frame_c),
			"disable_collision": true,
			"distance": 0.0,
			"linear": ["locked", "locked", "locked"],
			"angular": axes,
		})

	var profile := {
		"version": 1,
		"origin": origin_bone,
		"anchor": anchor_bone,
		"offset": anchor_y,
		"face_axis": face_axis,
		"drive_speed": 6.0,
		"drive_stiffness": 110.0,
		"gravity_cutoff": 2.5,
		"presets": {
			"Normal": {"friction": 0.7, "drive": 1.0, "damping": 2.0, "ccd": true},
			"Loose": {"friction": 0.4, "drive": 0.25, "damping": 0.6, "ccd": false},
			"Stiff": {"friction": 0.9, "drive": 2.0, "damping": 6.0, "ccd": true},
		},
		"bodies": bodies,
		"exclusions": exclusions,
		"joints": joints,
	}

	var out_dir := _ms_root().path_join("characters").path_join(asset_name)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var out_file := out_dir.path_join("physics.json")
	var f := FileAccess.open(out_file, FileAccess.WRITE)
	f.store_string(JSON.stringify(profile, "  ", false, true))
	f.close()
	print("WROTE PHYSICS ", asset_name, " bodies=", bodies.size(), " joints=", joints.size())
	sc.free()

func _bip01_ragdoll_specs(prefix: String, scale_f: float) -> Dictionary:
	var bodies := [
		{"bone": prefix + "Pelvis", "mass": 14.0 * scale_f, "radius": 0.12 * scale_f, "height": 0.26 * scale_f, "inertia": 0.14 * scale_f},
		{"bone": prefix + "Spine", "mass": 12.0 * scale_f, "radius": 0.12 * scale_f, "height": 0.24 * scale_f, "inertia": 0.12 * scale_f},
		{"bone": prefix + "Spine1", "mass": 12.0 * scale_f, "radius": 0.13 * scale_f, "height": 0.26 * scale_f, "inertia": 0.12 * scale_f},
		{"bone": prefix + "Neck", "mass": 4.5 * scale_f, "radius": 0.065 * scale_f, "height": 0.15 * scale_f, "inertia": 0.05 * scale_f},
		{"bone": prefix + "Head", "mass": 6.0 * scale_f, "radius": 0.11 * scale_f, "height": 0.22 * scale_f, "inertia": 0.07 * scale_f},
		{"bone": prefix + "L UpperArm", "mass": 5.0 * scale_f, "radius": 0.065 * scale_f, "height": 0.28 * scale_f, "inertia": 0.06 * scale_f},
		{"bone": prefix + "L Forearm", "mass": 3.5 * scale_f, "radius": 0.055 * scale_f, "height": 0.25 * scale_f, "inertia": 0.04 * scale_f},
		{"bone": prefix + "L Hand", "mass": 1.8 * scale_f, "radius": 0.045 * scale_f, "height": 0.12 * scale_f, "inertia": 0.02 * scale_f},
		{"bone": prefix + "R UpperArm", "mass": 5.0 * scale_f, "radius": 0.065 * scale_f, "height": 0.28 * scale_f, "inertia": 0.06 * scale_f},
		{"bone": prefix + "R Forearm", "mass": 3.5 * scale_f, "radius": 0.055 * scale_f, "height": 0.25 * scale_f, "inertia": 0.04 * scale_f},
		{"bone": prefix + "R Hand", "mass": 1.8 * scale_f, "radius": 0.045 * scale_f, "height": 0.12 * scale_f, "inertia": 0.02 * scale_f},
		{"bone": prefix + "L Thigh", "mass": 9.0 * scale_f, "radius": 0.085 * scale_f, "height": 0.36 * scale_f, "inertia": 0.09 * scale_f},
		{"bone": prefix + "L Calf", "mass": 6.0 * scale_f, "radius": 0.07 * scale_f, "height": 0.34 * scale_f, "inertia": 0.06 * scale_f},
		{"bone": prefix + "L Foot", "mass": 2.8 * scale_f, "radius": 0.055 * scale_f, "height": 0.16 * scale_f, "inertia": 0.03 * scale_f},
		{"bone": prefix + "R Thigh", "mass": 9.0 * scale_f, "radius": 0.085 * scale_f, "height": 0.36 * scale_f, "inertia": 0.09 * scale_f},
		{"bone": prefix + "R Calf", "mass": 6.0 * scale_f, "radius": 0.07 * scale_f, "height": 0.34 * scale_f, "inertia": 0.06 * scale_f},
		{"bone": prefix + "R Foot", "mass": 2.8 * scale_f, "radius": 0.055 * scale_f, "height": 0.16 * scale_f, "inertia": 0.03 * scale_f},
	]
	var joints := [
		[prefix + "Pelvis", prefix + "L Thigh", 45.0],
		[prefix + "Pelvis", prefix + "R Thigh", 45.0],
		[prefix + "Pelvis", prefix + "Spine", 25.0],
		[prefix + "Spine", prefix + "Spine1", 25.0],
		[prefix + "Spine1", prefix + "Neck", 30.0],
		[prefix + "Neck", prefix + "Head", 35.0],
		[prefix + "Spine1", prefix + "L UpperArm", 65.0],
		[prefix + "L UpperArm", prefix + "L Forearm", 55.0],
		[prefix + "L Forearm", prefix + "L Hand", 35.0],
		[prefix + "Spine1", prefix + "R UpperArm", 65.0],
		[prefix + "R UpperArm", prefix + "R Forearm", 55.0],
		[prefix + "R Forearm", prefix + "R Hand", 35.0],
		[prefix + "L Thigh", prefix + "L Calf", 55.0],
		[prefix + "L Calf", prefix + "L Foot", 35.0],
		[prefix + "R Thigh", prefix + "R Calf", 55.0],
		[prefix + "R Calf", prefix + "R Foot", 35.0],
	]
	var exclusions := [
		[prefix + "L Thigh", prefix + "R Thigh"],
		[prefix + "Spine", prefix + "L Thigh"],
		[prefix + "Spine", prefix + "R Thigh"],
		[prefix + "Spine1", prefix + "L UpperArm"],
		[prefix + "Spine1", prefix + "R UpperArm"],
	]
	return {"bodies": bodies, "joints": joints, "exclusions": exclusions}

func _init():
	# 1. Hero (85 bones) - keep ALL existing clips + add extra Havok Hero behavior clips
	var hero_pool := _load_res_clips([
		"res://compare/assets/clips/hero_full_clips.res",
		"res://compare/assets/hero_behavior_clips.res",
		"res://hero/assets/hero_motion.res",
	])
	var hero_map := {
		"Idle": ["idle_0", "idle"],
		"IdleToWalk": ["idle_to_walk"],
		"Walk": ["walk_0", "walk"],
		"IdleToRun": ["idle_to_run_0"],
		"Run": ["run_0", "run"],
		"RunSprint": ["run_sprint", "run_0"],
		"Turn180": ["run_face_180", "walk_face_180", "turn"],
		"StrafeForward": ["run_strafe_0", "walk_strafe_0"],
		"StrafeRight": ["run_strafe_90", "walk_strafe_90"],
		"StrafeBack": ["run_strafe_180", "walk_strafe_180"],
		"StrafeLeft": ["run_strafe_270", "walk_strafe_270"],
		"JumpSpot": ["jump_on_spot"],
		"RunJump": ["run_jump_ground", "jump_walk_all"],
		"Falling": ["inair_from_idle", "run_jump_inair"],
		"LandStop": ["land_from_jump", "inair_to_land_hard"],
		"LandRun": ["run_jump_land", "land_from_jump"],
		"VaultWall": ["vault_low_wall", "vault_low_wall_idle"],
		"ClimbJumpUp": ["idle_jump_grab_wall", "idle_jump_grab_platform"],
		"ClimbHang": ["wall_hang_idle", "platform_idle"],
		"ClimbUp": ["wall_hang_climb_to_idle", "platform_climb_to_idle"],
		"DropDown": ["wall_hang_drop_to_idle", "platform_drop_to_idle"],
		"Leap": ["run_dive_roll", "run_jump_ground"],
		"IntoCover": ["idle_to_cover_crouched", "idle_to_cover_standing"],
		"InCoverIdle": ["cover_crouched_idle", "cover_standing_idle"],
		"InCoverWalk": ["cover_crouched_walk", "cover_standing_walk"],
		"OutOfCover": ["cover_crouched_to_idle", "cover_standing_to_idle"],
		"IdleSword": ["idle_sword", "sword_idle_0"],
		"SwordDraw": ["idle_to_sword", "idle_to_sword_idle_0"],
		"SwordSheath": ["sword_idle_0", "idle_to_sword"],
		"SwordAttack0": ["sword_attack_0"],
		"SwordAttack90": ["sword_attack_90", "sword_attack_0"],
		"SwordAttack270": ["sword_attack_270", "sword_attack_0"],
		"SwordRun": ["sword_run_0", "run_0"],
		"SwordStepLeft": ["sword_step_left", "walk_strafe_270"],
		"LookAround": ["idle_look_around", "idle_0"],
		"WallPush": ["idle_push_against_wall", "run_to_push_against_wall"],
		"RunUpWall": ["run_up_wall_to_run", "wall_climb_up"],
		"WallClimbUp": ["wall_climb_up", "wall_hang_climb_to_idle"],
		"WallClimbLeft": ["wall_climb_left", "wall_hang_shuffle_left"],
		"PlatformIdle": ["platform_idle", "wall_hang_idle"],
		"PlatformShuffle": ["platform_shuffle_left", "wall_hang_shuffle_left"],
		"MeleeKick0": ["melee_kick_attack_0", "sword_attack_0"],
		"MeleeKick90": ["melee_kick_attack_90", "melee_kick_attack_0"],
		"MeleeKick180": ["melee_kick_attack_180", "melee_kick_attack_0"],
		"MeleeKick270": ["melee_kick_attack_270", "melee_kick_attack_0"],
		"WalkTurn90": ["walk_face_90", "walk_0"],
		"WalkTurn270": ["walk_face_270", "walk_0"],
	}
	var hero_loops := {
		"IdleToWalk": false, "IdleToRun": false, "Turn180": false,
		"JumpSpot": false, "RunJump": false, "LandStop": false, "LandRun": false,
		"VaultWall": false, "ClimbJumpUp": false, "ClimbUp": false, "DropDown": false, "Leap": false,
		"IntoCover": false, "OutOfCover": false, "RunUpWall": false,
		"SwordDraw": false, "SwordSheath": false, "SwordAttack0": false, "SwordAttack90": false, "SwordAttack270": false,
		"MeleeKick0": false, "MeleeKick90": false, "MeleeKick180": false, "MeleeKick270": false,
	}
	_export_character("Hero", "res://hero/assets/hero_skin.glb", hero_pool, hero_map, hero_loops, 1.0)

	# 2. Ninja (69 bones, scale 0.68) - keep ALL existing clips + add all 21 official Ninja clips
	var ninja_pool := _merge_pools([
		_load_extracted_json("ninja"),
		_load_res_clips(["res://compare/assets/clips/ninja_full_clips.res", "res://characters/assets/ninja_blue_motion.res"]),
	])
	var ninja_map := {
		"Idle": ["ninja_idle", "idle"],
		"IdleFront": ["ninja_idle_frontfacing", "ninja_idle"],
		"IdleImpatient": ["ninja_idle_impatient", "ninja_idle"],
		"IdleInterrupt": ["ninja_idle_interupt", "ninja_idle"],
		"Walk": ["ninja_walk", "walk"],
		"WalkBackward": ["ninja_walk_backward", "ninja_walk"],
		"Run": ["ninja_run", "run"],
		"Jump": ["ninja_jump", "jump"],
		"InAir": ["ninja_jump", "jump"],
		"FightIdle": ["ninja_fight_idle", "ninja_idle"],
		"KickLeft": ["ninja_kick_left", "kick"],
		"KickRight": ["ninja_kick_right", "kick"],
		"KickSoccer": ["ninja_kick_soccer", "ninja_kick_right"],
		"Scan": ["ninja_scan", "ninja_idle_impatient"],
		"Knockdown": ["ninja_falldown_front", "ninja_jump"],
		"GetupFront": ["ninja_getup_front", "ninja_jump"],
		"GetupBack": ["ninja_getup_back", "ninja_getup_front"],
		"StrafeLeft": ["ninja_strafe_left", "ninja_walk"],
		"StrafeRight": ["ninja_strafe_right", "ninja_walk"],
		"TurnLeft": ["ninja_turn_left", "ninja_walk"],
		"TurnRight": ["ninja_turn_right", "ninja_walk"],
		"Wave": ["ninja_wave", "ninja_scan"],
	}
	var ninja_loops := {
		"Jump": false, "KickLeft": false, "KickRight": false, "KickSoccer": false,
		"Knockdown": false, "GetupFront": false, "GetupBack": false, "Wave": false, "IdleInterrupt": false,
	}
	_export_character("Ninja", "res://characters/assets/ninja_blue.glb", ninja_pool, ninja_map, ninja_loops, 0.68)

	# 3. Soldier (114 bones) - keep ALL existing clips + hand signals + engaged layer + directional walk/jog
	var soldier_pool := _load_res_clips([
		"res://compare/assets/clips/soldier_full_clips.res",
		"res://compare/assets/soldier_behavior_clips.res",
		"res://soldier/assets/soldier_motion.res",
	])
	var soldier_map := {
		"Breathe": ["idle_m4_ready__v1_t1", "idle"],
		"LookAround": ["idle_m4_engaged__v1_t1", "idle_m4_ready__v1_t1"],
		"InspectWeapon": ["idle_m4_ready_inspect_cock_reload__v1_t1"],
		"Patrol": ["patrol_m4_ready__v1_t1", "walk_slow_m4_engaged__v1_t1"],
		"IdleToWalk": ["idle_to_walk_0_m4_ready__v1_t1", "walk_m4_ready__v1_t1"],
		"IdleToRun": ["idle_to_run_0_m4_ready__v1_t5", "idle_to_run_0_m4_engaged__v1_t2"],
		"Walk": ["walk_m4_ready__v1_t1", "walk_m4_engaged__v1_t1", "walk"],
		"Jog": ["jog_m4_ready__v1_t1", "jog"],
		"Run": ["run_m4_ready__v1_t5", "run_m4_engaged__v1_t2", "run"],
		"Turn180Run": ["walk_turn_180_m4_ready__v1_t1", "turn_left_inplace_m4_engaged__v1_t1"],
		"Vault": ["walk_vault_low_wall__v1_t2_rdo_01_b", "vault"],
		"KneelIdle": ["kneel_m4_ready__v1_t1"],
		"AimForward": ["aim_m4_forward__v1_t1_rdo_01_b"],
		"AimUp": ["aim_m4_up__v1_t1_rdo_01_b"],
		"AimDown": ["aim_m4_down__v1_t1_rdo_01_b"],
		"AimRight": ["aim_m4_forward__v1_t1_rdo_03_b", "aim_m4_forward__v1_t1_rdo_02_b"],
		"AimLeft": ["aim_m4_forward__v1_t1_rdo_06_b", "aim_m4_forward__v1_t1_rdo_07_b"],
		"Death": ["death_shot_chest_front__v1_t1_rdo_01_b_f30_70"],
		"RagdollPose": ["death_shot_chest_front__v1_t1_rdo_01_b_f30_70"],
		"EngagedIdle": ["idle_m4_engaged__v1_t1"],
		"EngagedUpperBody": ["idle_m4_engaged__v1_t1_upperbody", "idle_m4_engaged__v1_t1"],
		"EngagedWalk": ["walk_m4_engaged__v1_t1"],
		"EngagedJog": ["jog_m4_engaged__v1_t1"],
		"EngagedRun": ["run_m4_engaged__v1_t2"],
		"HandSignalFreeze": ["hand_signal_freeze_m4_ready__v1_t1_leftarm"],
		"HandSignalMoveUp": ["hand_signal_move_up_m4_ready__v1_t1_leftarm"],
		"HandSignalStop": ["hand_signal_stop_m4_ready__v1_t2_leftarm"],
		"WalkJump": ["walk_jump__v1_t1_rdo_01_b"],
		"StrafeRight": ["walk_strafe_90_m4_ready__v1_t1_rdo_01_b"],
		"StrafeLeft": ["walk_strafe_270_m4_ready__v1_t1_rdo_01_b"],
		"StrafeBack": ["walk_strafe_180_m4_ready__v1_t1_rdo_01_b"],
	}
	var soldier_loops := {
		"InspectWeapon": false, "IdleToWalk": false, "IdleToRun": false,
		"Turn180Run": false, "Vault": false, "Death": false, "WalkJump": false,
		"HandSignalFreeze": false, "HandSignalMoveUp": false, "HandSignalStop": false,
	}
	_export_character("Soldier", "res://soldier/assets/soldier_skin.glb", soldier_pool, soldier_map, soldier_loops, 1.0)

	# 4. Ninja_Staff (95 bones, scale 1.08)
	var nstaff_pool := _merge_pools([
		_load_res_clips(["res://characters/assets/ninja_staff_motion.res"]),
		ninja_pool,
	])
	var nstaff_map := {
		"Idle": ["swing", "ninja_idle"],
		"FightIdle": ["ninja_fight_idle", "swing"],
		"Walk": ["ninja_walk", "swing"],
		"Run": ["ninja_run", "swing"],
		"Attack": ["swing", "ninja_kick_right"],
		"Jump": ["ninja_jump", "swing"],
		"Knockdown": ["ninja_falldown_front", "swing"],
		"GetupFront": ["ninja_getup_front", "swing"],
	}
	var nstaff_cross := {"FightIdle": true, "Walk": true, "Run": true, "Jump": true, "Knockdown": true, "GetupFront": true}
	var nstaff_vy := _export_character("Ninja_Staff", "res://characters/assets/ninja_staff.glb", nstaff_pool, nstaff_map, {"Attack": false, "Jump": false, "Knockdown": false, "GetupFront": false}, 1.08, nstaff_cross, {"FightIdle": 0.72, "Walk": 0.72, "Run": 0.72, "Jump": 0.72, "Knockdown": 0.72, "GetupFront": 0.72})
	var nstaff_rag := _bip01_ragdoll_specs("Bip01 ", 1.08)
	_build_physics_profile("Ninja_Staff", "res://characters/assets/ninja_staff.glb", 1.08, "Character_Root", "Bip01 Pelvis", [0.0, 0.0, 1.0], nstaff_rag.bodies, nstaff_rag.joints, nstaff_rag.exclusions, nstaff_vy)

	# 5. FlyingImp (66 bones, scale 0.55)
	var imp_pool := _merge_pools([
		_load_extracted_json("flying_imp"),
		_load_res_clips(["res://characters/assets/flying_imp_motion.res"]),
	])
	var imp_map := {
		"Idle": ["flyingimpidle", "idle"],
		"NeutralGun": ["flyingimpneutralgun", "flyingimpidle"],
		"FlyForward": ["flyingimpflyforward", "fly"],
		"FlyBackwards": ["flyingimpflybackwards", "fly"],
		"FlyLeft": ["flyingimpflyleft", "fly"],
		"ForwardSword": ["flyingimpforwardsword", "sword"],
		"BackwardsSword": ["flyingimpbackwardssword", "sword"],
		"FastForwardSword": ["flyingimpfastforwardsword", "sword"],
		"BackwardsGun": ["flyingimpbackwardsgun", "shoot"],
		"FastForwardGun": ["flyingimpfastforwardgun", "shoot"],
		"AttachSword": ["flyingimpattachsword01", "sword"],
		"AttackSword": ["flyingimpattacksword02", "sword"],
		"ShootShort": ["flyingimpshootgunshort", "shoot"],
		"ShootLong": ["flyingimpshootgunlong", "shoot"],
	}
	var imp_loops := {"AttachSword": false, "AttackSword": false, "ShootShort": false, "ShootLong": false}
	var imp_vy := _export_character("FlyingImp", "res://characters/assets/flying_imp.glb", imp_pool, imp_map, imp_loops, 0.55)
	var imp_rag := {
		"bodies": [
			{"bone": "Bip01 Pelvis", "mass": 7.0, "radius": 0.08, "height": 0.16, "inertia": 0.06},
			{"bone": "Bip01 Spine", "mass": 6.0, "radius": 0.08, "height": 0.16, "inertia": 0.06},
			{"bone": "Bip01 Spine1", "mass": 6.0, "radius": 0.08, "height": 0.16, "inertia": 0.06},
			{"bone": "Bip01 Neck", "mass": 2.5, "radius": 0.045, "height": 0.10, "inertia": 0.02},
			{"bone": "Bip01 Head", "mass": 3.5, "radius": 0.08, "height": 0.15, "inertia": 0.03},
			{"bone": "Bip01 L UpperArm", "mass": 2.5, "radius": 0.045, "height": 0.16, "inertia": 0.02},
			{"bone": "Bip01 L Hand", "mass": 1.2, "radius": 0.04, "height": 0.10, "inertia": 0.01},
			{"bone": "Bip01 R UpperArm", "mass": 2.5, "radius": 0.045, "height": 0.16, "inertia": 0.02},
			{"bone": "Bip01 R Hand", "mass": 1.2, "radius": 0.04, "height": 0.10, "inertia": 0.01},
			{"bone": "Bip01 L Thigh", "mass": 4.0, "radius": 0.055, "height": 0.20, "inertia": 0.04},
			{"bone": "Bip01 L Calf", "mass": 2.8, "radius": 0.045, "height": 0.18, "inertia": 0.03},
			{"bone": "Bip01 L Foot", "mass": 1.5, "radius": 0.04, "height": 0.10, "inertia": 0.01},
			{"bone": "Bip01 R Thigh", "mass": 4.0, "radius": 0.055, "height": 0.20, "inertia": 0.04},
			{"bone": "Bip01 R Calf", "mass": 2.8, "radius": 0.045, "height": 0.18, "inertia": 0.03},
			{"bone": "Bip01 R Foot", "mass": 1.5, "radius": 0.04, "height": 0.10, "inertia": 0.01},
		],
		"joints": [
			["Bip01 Pelvis", "Bip01 L Thigh", 45.0],
			["Bip01 Pelvis", "Bip01 R Thigh", 45.0],
			["Bip01 Pelvis", "Bip01 Spine", 25.0],
			["Bip01 Spine", "Bip01 Spine1", 25.0],
			["Bip01 Spine1", "Bip01 Neck", 30.0],
			["Bip01 Neck", "Bip01 Head", 35.0],
			["Bip01 Spine1", "Bip01 L UpperArm", 65.0],
			["Bip01 L UpperArm", "Bip01 L Hand", 55.0],
			["Bip01 Spine1", "Bip01 R UpperArm", 65.0],
			["Bip01 R UpperArm", "Bip01 R Hand", 55.0],
			["Bip01 L Thigh", "Bip01 L Calf", 55.0],
			["Bip01 L Calf", "Bip01 L Foot", 35.0],
			["Bip01 R Thigh", "Bip01 R Calf", 55.0],
			["Bip01 R Calf", "Bip01 R Foot", 35.0],
		],
		"exclusions": [["Bip01 L Thigh", "Bip01 R Thigh"], ["Bip01 Spine", "Bip01 L Thigh"], ["Bip01 Spine", "Bip01 R Thigh"]],
	}
	_build_physics_profile("FlyingImp", "res://characters/assets/flying_imp.glb", 0.55, "Bip01 Pelvis", "Bip01 Pelvis", [0.0, 0.0, 1.0], imp_rag.bodies, imp_rag.joints, imp_rag.exclusions, imp_vy)

	# 6. HivequeenDischarger (14 bones, animated bio-gun, scale 3.8 standalone)
	var hq_pool := _merge_pools([
		_load_extracted_json("hivequeen"),
		_load_res_clips(["res://characters/assets/hivequeen_motion.res"]),
	])
	_export_character("HivequeenDischarger", "res://characters/assets/hivequeen.glb", hq_pool, {
		"Idle": ["hivequeen_discharger_anim", "discharge"],
		"Shoot": ["hivequeen_discharger_anim", "discharge"],
	}, {"Shoot": false}, 3.8)

	# 7. Orc_Captain (73 bones, scale 1.0)
	var cap_pool := _merge_pools([
		_load_extracted_json("orcs_captain"),
		_load_res_clips(["res://characters/assets/orc_captain_motion.res"]),
	])
	var cap_map := {
		"Idle": ["orc_captain_broadsword_idle", "idle"],
		"Walk": ["orc_captain_broadsword_walk", "walk"],
		"Jog": ["orc_captain_broadsword_jog", "jog"],
		"Defend": ["orc_captain_broadsword_defend", "orc_captain_broadsword_idle"],
		"IdleAttack": ["orc_captain_broadsword_idle_attack", "slash"],
		"JogAttack": ["orc_captain_broadsword_jog_attack", "slash"],
		"SlashIdle": ["orc_captain_broadsword_slash_from_idle", "slash"],
		"SlashJog": ["orc_captain_broadsword_slash_from_jog", "slash"],
		"Taunt": ["orc_captain_broadsword_idle_taunt", "taunt"],
		"SwordPlay": ["orc_captain_broadsword_idle_swordplay", "taunt"],
		"GetupQuick": ["orc_captain_broadsword_getup_quick", "idle"],
		"GetupSlow": ["orc_captain_broadsword_getup_slow", "idle"],
		"WalkLeft": ["orc_captain_broadsword_walk_turnleft_90", "walk"],
		"WalkRight": ["orc_captain_broadsword_walk_turnright_90", "walk"],
		"Turn180": ["orc_captain_broadsword_walk_turn_180", "walk"],
	}
	var cap_loops := {"IdleAttack": false, "JogAttack": false, "SlashIdle": false, "SlashJog": false, "Taunt": false, "SwordPlay": false, "GetupQuick": false, "GetupSlow": false}
	var cap_vy := _export_character("Orc_Captain", "res://characters/assets/orc_captain.glb", cap_pool, cap_map, cap_loops, 1.0)
	var cap_rag := _bip01_ragdoll_specs("Orc_Bip01 ", 1.0)
	_build_physics_profile("Orc_Captain", "res://characters/assets/orc_captain.glb", 1.0, "Orc_Character_Root", "Orc_Bip01 Pelvis", [0.0, 0.0, 1.0], cap_rag.bodies, cap_rag.joints, cap_rag.exclusions, cap_vy)

	# 8. Orc_Grunt (73 bones, scale 1.0)
	var grunt_pool := _merge_pools([
		_load_extracted_json("orcs_grunt"),
		_load_res_clips(["res://characters/assets/orc_grunt_motion.res"]),
	])
	var grunt_map := {
		"Idle": ["orc_grunt_club_idle", "idle"],
		"Walk": ["orc_grunt_club_walk", "walk"],
		"Jog": ["orc_grunt_club_jog", "jog"],
		"Defend": ["orc_grunt_club_defend", "orc_grunt_club_idle"],
		"AttackSlash": ["orc_grunt_club_attack_slash", "slash"],
		"Taunt": ["orc_grunt_club_taunt", "taunt"],
		"HitBack": ["orc_grunt_club_get_hit_blownback", "slash"],
		"HitLying": ["orc_grunt_club_get_hit_lying_down", "idle"],
		"GetupFront": ["orc_grunt_club_get_up_from_front", "idle"],
		"GetupBack": ["orc_grunt_club_get_up_from_back", "idle"],
		"TurnLeft": ["orc_grunt_club_turnleft_90", "walk"],
		"TurnRight": ["orc_grunt_club_turnright_90", "walk"],
		"Turn180": ["orc_grunt_club_turn_180", "walk"],
	}
	var grunt_loops := {"AttackSlash": false, "Taunt": false, "HitBack": false, "HitLying": false, "GetupFront": false, "GetupBack": false}
	_export_character("Orc_Grunt", "res://characters/assets/orc_grunt.glb", grunt_pool, grunt_map, grunt_loops, 1.0)

	# 9. Orc_Troll (90 bones, scale 0.62 -> 2.41m tall)
	var troll_pool := _merge_pools([
		_load_extracted_json("orcs_troll"),
		_load_res_clips(["res://characters/assets/orc_troll_motion.res"]),
	])
	var troll_map := {
		"Idle": ["troll_idle", "idle"],
		"Walk": ["troll_walk", "walk"],
		"Run": ["troll_run", "run"],
		"SlamOne": ["troll_hammer_slam_onehand", "slam"],
		"SlamTwo": ["troll_hammer_slam_twohands", "slam"],
		"SwingFront": ["troll_hammer_swingfront", "slam"],
		"SwingLeft": ["troll_hammer_swingleft", "slam"],
		"SwingRight": ["troll_hammer_swingright", "slam"],
		"Swipe": ["troll_hammer_swipe", "slam"],
		"Roar": ["troll_hammer_roar", "roar"],
		"HitFront": ["troll_get_hit_from_front", "roar"],
		"HitBack": ["troll_get_hit_from_back", "roar"],
		"KnockedDown": ["troll_knocked_down_onto_back", "idle"],
		"StandUp": ["troll_standup_from_back", "idle"],
	}
	var troll_loops := {"SlamOne": false, "SlamTwo": false, "SwingFront": false, "SwingLeft": false, "SwingRight": false, "Swipe": false, "Roar": false, "HitFront": false, "HitBack": false, "KnockedDown": false, "StandUp": false}
	var troll_vy := _export_character("Orc_Troll", "res://characters/assets/orc_troll.glb", troll_pool, troll_map, troll_loops, 0.62)
	var troll_rag := _bip01_ragdoll_specs("Bip01 ", 0.85)
	_build_physics_profile("Orc_Troll", "res://characters/assets/orc_troll.glb", 0.62, "Character_Root", "Bip01 Pelvis", [0.0, 0.0, 1.0], troll_rag.bodies, troll_rag.joints, troll_rag.exclusions, troll_vy)

	# 10. SiegeFiend (34 bones quadruped, scale 1.65)
	var sf_pool := _merge_pools([
		_load_extracted_json("siege_fiend"),
		_load_res_clips(["res://characters/assets/siege_fiend_motion.res"]),
	])
	var sf_map := {
		"Neutral": ["siegefiend_neutral", "neutral"],
		"MoveForward": ["siegefiend_moveforward", "move"],
		"TurnLeft": ["siegefiend_turnleft_45degrees", "turn_left"],
		"TurnRight": ["siegefiend_turnright_45degrees", "turn_right"],
	}
	_export_character("SiegeFiend", "res://characters/assets/siege_fiend.glb", sf_pool, sf_map, {}, 1.65)

	# 11. Layering_Singer (66 bones, scale 1.20)
	var lay_pool := _merge_pools([
		_load_extracted_json("layering"),
		_load_res_clips(["res://characters/assets/singer_motion.res"]),
	])
	var lay_map := {
		"Sing": ["singer_partitions_sing", "sing"],
		"SingArms": ["singer_partitions_sing_arms", "sing"],
		"Walk": ["gingerbread_partitions_walk", "singer_partitions_sing"],
	}
	_export_character("Layering_Singer", "res://characters/assets/singer.glb", lay_pool, lay_map, {}, 1.20, {"Walk": true}, {"Walk": 0.95})

	# 12..17. Retargeting Characters (Boy, Girl, Female_Ponytail, Female_Dress, Male_Nocape, Male_Cape)
	var ret_pool := _merge_pools([
		_load_extracted_json("retargeting"),
		ninja_pool,
	])
	var ret_map := {
		"Walk": ["male_nocape_walk", "female_ponytail_walk", "ninja_default_walk"],
		"WalkSlow": ["male_nocape_walk_slow", "female_ponytail_walk"],
		"WalkBack": ["female_ponytail_walkbackwards", "female_dress_walkbackwards"],
		"RunJump": ["boy_default_runjump", "girl_default_dive"],
		"Dive": ["girl_default_dive", "boy_default_runjump"],
		"CapeWalk": ["male_cape_walk", "male_nocape_walk"],
		"NinjaWalk": ["ninja_default_walk", "ninja_walk"],
	}
	var ret_all_cross := {"Walk": true, "WalkSlow": true, "WalkBack": true, "RunJump": true, "Dive": true, "CapeWalk": true, "NinjaWalk": true}
	var ret_specs := [
		["Retarget_Boy", "res://characters/assets/boy.glb", 1.0, 0.78],
		["Retarget_Girl", "res://characters/assets/girl.glb", 1.0, 0.78],
		["Retarget_Female_Ponytail", "res://characters/assets/female_ponytail.glb", 1.0, 0.95],
		["Retarget_Female_Dress", "res://characters/assets/female_dress.glb", 1.0, 0.95],
		["Retarget_Male_Nocape", "res://characters/assets/male_nocape.glb", 1.0, 1.0],
		["Retarget_Male_Cape", "res://characters/assets/male_cape.glb", 1.0, 1.0],
	]
	for rs in ret_specs:
		var rname: String = rs[0]
		var rglb: String = rs[1]
		var rscale: float = rs[2]
		var pratio: float = rs[3]
		var prat_map := {}
		for ck in ret_map:
			prat_map[ck] = pratio
		_export_character(rname, rglb, ret_pool, ret_map, {"RunJump": false, "Dive": false}, rscale, ret_all_cross, prat_map)

	print("BUILD_ALL_HAVOK_ASSETS_DONE count=17")
	quit(0)
