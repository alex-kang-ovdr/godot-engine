@tool
extends SceneTree

# Converts official Havok SDK Hero (85 bones), Ninja (69 bones), and Soldier (114 bones)
# assets + extracted clip libraries from playforge/animation_studio into self-contained
# GLB 2.0 files in playforge/motion_studio/.local-assets/<Name>/rig.glb and v1 physics
# profiles in playforge/motion_studio/characters/<Name>/physics.json.
#
# Run with:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../playforge/animation_studio -s ../motion_studio/tools/build_havok_demo_assets.gd

func _ms_root() -> String:
	return ProjectSettings.globalize_path("res://").path_join("../motion_studio").simplify_path()

func _load_motion_clips(res_paths: Array) -> Dictionary:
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
				out[kl] = clips[k]
	return out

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

func _build_anim_from_clip(clip: Dictionary, bones_count: int, skel_bone_names: Array, node_prefix: String, loop_flag: bool) -> Animation:
	var anim := Animation.new()
	var dur := maxf(0.05, float(clip.get("duration", 1.0)))
	var fps := float(clip.get("fps", 60.0))
	if fps <= 0.1:
		fps = 60.0
	anim.length = dur
	anim.loop_mode = Animation.LOOP_LINEAR if loop_flag else Animation.LOOP_NONE
	var seen_bones := {}
	for tr_raw in clip.get("tracks", []):
		if not tr_raw is Dictionary:
			continue
		var tr: Dictionary = tr_raw
		var bi := int(tr.get("bone", -1))
		if bi < 0 or bi >= bones_count or bi >= skel_bone_names.size():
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
			t = clampf(t, 0.0, dur)
			anim.position_track_insert_key(pos_t, t, pv)
			anim.rotation_track_insert_key(rot_t, t, qv)
			anim.scale_track_insert_key(scl_t, t, sv)
	return anim

func _export_character_glb(asset_name: String, src_glb_res: String, clip_pool: Dictionary, clip_map: Dictionary, loop_overrides: Dictionary, uniform_scale: float) -> Skeleton3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	st.use_named_skin_binds = true
	st.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	var err := doc.append_from_file(ProjectSettings.globalize_path(src_glb_res), st)
	if err != OK:
		push_error("Failed to open GLB: " + src_glb_res)
		return null
	var imported := doc.generate_scene(st)
	if imported == null:
		push_error("Failed to generate scene: " + src_glb_res)
		return null

	for old_ap in imported.find_children("*", "AnimationPlayer", true, false):
		old_ap.free()

	var skels := imported.find_children("*", "Skeleton3D", true, false)
	if skels.size() != 1:
		push_error("Expected 1 skeleton in " + src_glb_res + ", got " + str(skels.size()))
		imported.free()
		return null
	var skel: Skeleton3D = skels[0]
	var bone_names := []
	for i in skel.get_bone_count():
		bone_names.append(skel.get_bone_name(i))

	var export_root := Node3D.new()
	export_root.name = asset_name + "Asset"
	imported.name = "Visual"
	# Rotate Havok +Z forward character to Godot -Z forward and scale Ninja if oversized.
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
	for target_clip_name in clip_map:
		var cdict := _pick_clip(clip_pool, clip_map[target_clip_name])
		var loop_flag: bool = bool(loop_overrides.get(target_clip_name, true))
		var anim := _build_anim_from_clip(cdict, bone_names.size(), bone_names, skel_rel, loop_flag)
		lib.add_animation(target_clip_name, anim)
	ap.add_animation_library("", lib)

	var out_dir := _ms_root().path_join(".local-assets").path_join(asset_name)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var out_path := out_dir.path_join("rig.glb")

	var out_doc := GLTFDocument.new()
	var out_st := GLTFState.new()
	out_st.use_named_skin_binds = true
	var aerr := out_doc.append_from_scene(export_root, out_st)
	if aerr != OK:
		push_error("append_from_scene failed for " + asset_name + ": " + str(aerr))
		export_root.free()
		return null
	var werr := out_doc.write_to_filesystem(out_st, out_path)
	if werr != OK:
		push_error("write_to_filesystem failed for " + out_path + ": " + str(werr))
		export_root.free()
		return null

	print("EXPORTED ", asset_name, " -> ", out_path, " bones=", skel.get_bone_count(), " clips=", clip_map.size())
	export_root.free()
	return null

func _arr7(xf: Transform3D) -> Array:
	var q := xf.basis.orthonormalized().get_rotation_quaternion().normalized()
	return [xf.origin.x, xf.origin.y, xf.origin.z, q.x, q.y, q.z, q.w]

func _build_physics_profile(asset_name: String, src_glb_res: String, uniform_scale: float, origin_bone: String, anchor_bone: String, face_axis: Array, body_specs: Array, joints_spec: Array, extra_exclusions: Array = []) -> void:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_file(ProjectSettings.globalize_path(src_glb_res), st)
	var sc := doc.generate_scene(st)
	var skel: Skeleton3D = sc.find_children("*", "Skeleton3D", true, false)[0]
	var char_to_skel := Transform3D(Basis(Vector3.UP, PI) * Basis.from_scale(Vector3.ONE * uniform_scale), Vector3.ZERO)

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
	if origin_bone != anchor_bone:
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
	print("WROTE PHYSICS ", asset_name, " -> ", out_file, " bodies=", bodies.size(), " joints=", joints.size())
	sc.free()

func _init():
	# 1. Hero (85 bones, Broadsword & Dagger)
	var hero_pool := _load_motion_clips([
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
	}
	var hero_loops := {
		"IdleToWalk": false, "IdleToRun": false, "Turn180": false,
		"JumpSpot": false, "RunJump": false, "LandStop": false, "LandRun": false,
		"VaultWall": false, "ClimbJumpUp": false, "ClimbUp": false, "DropDown": false, "Leap": false,
		"IntoCover": false, "OutOfCover": false,
		"SwordDraw": false, "SwordSheath": false, "SwordAttack0": false, "SwordAttack90": false, "SwordAttack270": false,
	}
	_export_character_glb("Hero", "res://hero/assets/hero_skin.glb", hero_pool, hero_map, hero_loops, 1.0)

	# 2. Ninja (69 bones, Ragdoll/Getup + ProxyControlsWithJump + Combat)
	var ninja_pool := _load_motion_clips([
		"res://compare/assets/clips/ninja_full_clips.res",
		"res://characters/assets/ninja_blue_motion.res",
	])
	var ninja_map := {
		"Idle": ["ninja_idle", "idle"],
		"Walk": ["ninja_walk", "walk"],
		"Run": ["ninja_run", "run"],
		"Jump": ["ninja_jump", "jump"],
		"InAir": ["ninja_jump", "jump"],
		"FightIdle": ["ninja_fight_idle", "ninja_idle"],
		"KickLeft": ["ninja_kick_left", "kick"],
		"KickRight": ["ninja_kick_right", "kick"],
		"Scan": ["ninja_scan", "ninja_idle_impatient"],
		"Knockdown": ["ninja_falldown_front", "ninja_jump"],
		"GetupFront": ["ninja_getup_front", "ninja_jump"],
		"GetupBack": ["ninja_getup_front", "ninja_jump"],
	}
	var ninja_loops := {
		"Jump": false, "KickLeft": false, "KickRight": false,
		"Knockdown": false, "GetupFront": false, "GetupBack": false,
	}
	_export_character_glb("Ninja", "res://characters/assets/ninja_blue.glb", ninja_pool, ninja_map, ninja_loops, 0.68)

	# Havok ragdoll_ninja_spec.json 18-body hierarchy mapped to ninja_blue.glb 69-bone skeleton
	var ninja_bodies := [
		{"bone": "Bip01 Pelvis", "mass": 12.0, "radius": 0.11, "height": 0.24, "inertia": 0.12},
		{"bone": "Bip01 Spine", "mass": 10.0, "radius": 0.10, "height": 0.22, "inertia": 0.10},
		{"bone": "Bip01 Spine1", "mass": 10.0, "radius": 0.11, "height": 0.24, "inertia": 0.10},
		{"bone": "Bip01 Spine2", "mass": 12.0, "radius": 0.12, "height": 0.26, "inertia": 0.12},
		{"bone": "Bip01 Neck", "mass": 4.0, "radius": 0.06, "height": 0.14, "inertia": 0.04},
		{"bone": "Bip01 Head", "mass": 5.5, "radius": 0.10, "height": 0.22, "inertia": 0.06},
		{"bone": "Bip01 L Clavicle", "mass": 3.0, "radius": 0.05, "height": 0.14, "inertia": 0.03},
		{"bone": "Bip01 L UpperArm", "mass": 4.5, "radius": 0.06, "height": 0.26, "inertia": 0.05},
		{"bone": "Bip01 L Forearm", "mass": 3.5, "radius": 0.05, "height": 0.24, "inertia": 0.04},
		{"bone": "Bip01 R Clavicle", "mass": 3.0, "radius": 0.05, "height": 0.14, "inertia": 0.03},
		{"bone": "Bip01 R UpperArm", "mass": 4.5, "radius": 0.06, "height": 0.26, "inertia": 0.05},
		{"bone": "Bip01 R Forearm", "mass": 3.5, "radius": 0.05, "height": 0.24, "inertia": 0.04},
		{"bone": "Bip01 L Thigh", "mass": 8.5, "radius": 0.08, "height": 0.36, "inertia": 0.09},
		{"bone": "Bip01 L Calf", "mass": 5.5, "radius": 0.065, "height": 0.34, "inertia": 0.06},
		{"bone": "Bip01 L Foot", "mass": 2.5, "radius": 0.05, "height": 0.16, "inertia": 0.03},
		{"bone": "Bip01 R Thigh", "mass": 8.5, "radius": 0.08, "height": 0.36, "inertia": 0.09},
		{"bone": "Bip01 R Calf", "mass": 5.5, "radius": 0.065, "height": 0.34, "inertia": 0.06},
		{"bone": "Bip01 R Foot", "mass": 2.5, "radius": 0.05, "height": 0.16, "inertia": 0.03},
	]
	var ninja_joints := [
		["Bip01 Pelvis", "Bip01 L Thigh", 45.0],
		["Bip01 Pelvis", "Bip01 R Thigh", 45.0],
		["Bip01 Pelvis", "Bip01 Spine", 25.0],
		["Bip01 Spine", "Bip01 Spine1", 25.0],
		["Bip01 Spine1", "Bip01 Spine2", 25.0],
		["Bip01 Spine2", "Bip01 Neck", 30.0],
		["Bip01 Neck", "Bip01 Head", 35.0],
		["Bip01 Spine2", "Bip01 L Clavicle", 25.0],
		["Bip01 L Clavicle", "Bip01 L UpperArm", 65.0],
		["Bip01 L UpperArm", "Bip01 L Forearm", 55.0],
		["Bip01 Spine2", "Bip01 R Clavicle", 25.0],
		["Bip01 R Clavicle", "Bip01 R UpperArm", 65.0],
		["Bip01 R UpperArm", "Bip01 R Forearm", 55.0],
		["Bip01 L Thigh", "Bip01 L Calf", 55.0],
		["Bip01 L Calf", "Bip01 L Foot", 35.0],
		["Bip01 R Thigh", "Bip01 R Calf", 55.0],
		["Bip01 R Calf", "Bip01 R Foot", 35.0],
	]
	var ninja_exclusions := [
		["Bip01 L Thigh", "Bip01 R Thigh"],
		["Bip01 Spine", "Bip01 L Thigh"],
		["Bip01 Spine", "Bip01 R Thigh"],
		["Bip01 Neck", "Bip01 L Clavicle"],
		["Bip01 Neck", "Bip01 R Clavicle"],
		["Bip01 Spine2", "Bip01 L UpperArm"],
		["Bip01 Spine2", "Bip01 R UpperArm"],
		["Bip01 L Clavicle", "Bip01 R Clavicle"],
	]
	_build_physics_profile("Ninja", "res://characters/assets/ninja_blue.glb", 0.68, "Bip01", "Bip01 Pelvis", [0.0, 0.0, 1.0], ninja_bodies, ninja_joints, ninja_exclusions)

	# 3. Soldier (114 bones, FireTeamLeader M4 Tactical + Aim IK + 15-body Ragdoll)
	var soldier_pool := _load_motion_clips([
		"res://compare/assets/clips/soldier_full_clips.res",
		"res://compare/assets/soldier_behavior_clips.res",
		"res://soldier/assets/soldier_motion.res",
	])
	var soldier_map := {
		"Breathe": ["idle_m4_ready__v1_t1", "idle"],
		"LookAround": ["idle_m4_engaged__v1_t1", "idle_m4_ready__v1_t1"],
		"InspectWeapon": ["idle_m4_ready_inspect_cock_reload__v1_t1"],
		"Patrol": ["walk_slow_m4_engaged__v1_t1", "walk_m4_ready__v1_t1"],
		"IdleToWalk": ["idle_to_walk_m4_ready__v1_t1", "walk_m4_ready__v1_t1"],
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
	}
	var soldier_loops := {
		"InspectWeapon": false, "IdleToWalk": false, "IdleToRun": false,
		"Turn180Run": false, "Vault": false, "Death": false,
	}
	_export_character_glb("Soldier", "res://soldier/assets/soldier_skin.glb", soldier_pool, soldier_map, soldier_loops, 1.0)

	# Havok havok_soldier_ragdoll_spec.json 15-body hierarchy mapped to soldier_skin.glb 114-bone skeleton
	# Root_M (idx 1) is the true parent of BOTH BackA_M (idx 2) and HipBase_M (idx 91).
	var soldier_bodies := [
		{"bone": "Root_M", "mass": 14.0, "radius": 0.11, "height": 0.24, "inertia": 0.14},
		{"bone": "BackA_M", "mass": 32.0, "radius": 0.13, "height": 0.34, "inertia": 0.28},
		{"bone": "Neck1_M", "mass": 6.0, "radius": 0.08, "height": 0.20, "inertia": 0.06},
		{"bone": "Shoulder_L", "mass": 6.0, "radius": 0.065, "height": 0.24, "inertia": 0.06},
		{"bone": "Elbow_L", "mass": 4.5, "radius": 0.055, "height": 0.24, "inertia": 0.04},
		{"bone": "Wrist_L", "mass": 2.0, "radius": 0.045, "height": 0.12, "inertia": 0.02},
		{"bone": "Shoulder_R", "mass": 6.0, "radius": 0.065, "height": 0.24, "inertia": 0.06},
		{"bone": "Elbow_R", "mass": 4.5, "radius": 0.055, "height": 0.24, "inertia": 0.04},
		{"bone": "Wrist_R", "mass": 2.5, "radius": 0.045, "height": 0.12, "inertia": 0.02},
		{"bone": "Hip_L", "mass": 12.0, "radius": 0.08, "height": 0.36, "inertia": 0.11},
		{"bone": "Knee_L", "mass": 8.0, "radius": 0.065, "height": 0.36, "inertia": 0.07},
		{"bone": "Ankle_L", "mass": 3.5, "radius": 0.055, "height": 0.16, "inertia": 0.03},
		{"bone": "Hip_R", "mass": 12.0, "radius": 0.08, "height": 0.36, "inertia": 0.11},
		{"bone": "Knee_R", "mass": 8.0, "radius": 0.065, "height": 0.36, "inertia": 0.07},
		{"bone": "Ankle_R", "mass": 3.5, "radius": 0.055, "height": 0.16, "inertia": 0.03},
	]
	var soldier_joints := [
		["Root_M", "BackA_M", 28.0],
		["BackA_M", "Neck1_M", 32.0],
		["BackA_M", "Shoulder_L", 60.0],
		["Shoulder_L", "Elbow_L", 55.0],
		["Elbow_L", "Wrist_L", 35.0],
		["BackA_M", "Shoulder_R", 60.0],
		["Shoulder_R", "Elbow_R", 55.0],
		["Elbow_R", "Wrist_R", 35.0],
		["Root_M", "Hip_L", 45.0],
		["Hip_L", "Knee_L", 55.0],
		["Knee_L", "Ankle_L", 30.0],
		["Root_M", "Hip_R", 45.0],
		["Hip_R", "Knee_R", 55.0],
		["Knee_R", "Ankle_R", 30.0],
	]
	var soldier_exclusions := [
		["Hip_L", "Hip_R"],
		["BackA_M", "Hip_L"],
		["BackA_M", "Hip_R"],
		["Neck1_M", "Shoulder_L"],
		["Neck1_M", "Shoulder_R"],
		["Shoulder_L", "Shoulder_R"],
		["Root_M", "Shoulder_L"],
		["Root_M", "Shoulder_R"],
	]
	_build_physics_profile("Soldier", "res://soldier/assets/soldier_skin.glb", 1.0, "DeformationSystem", "Root_M", [0.0, 0.0, 1.0], soldier_bodies, soldier_joints, soldier_exclusions)

	quit()
