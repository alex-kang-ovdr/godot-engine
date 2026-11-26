extends SceneTree

const DT := 1.0 / 60.0

var _pass_count := 0
var _fail_count := 0


func _check(p_name: String, p_ok: bool, p_detail: String) -> void:
	if p_ok:
		_pass_count += 1
		print("PFTEST " + JSON.stringify({"status": "PASS", "test": p_name, "detail": p_detail}))
	else:
		_fail_count += 1
		print("PFTEST " + JSON.stringify({"status": "FAIL", "test": p_name, "detail": p_detail}))


func _initialize() -> void:
	print("PFTEST " + JSON.stringify({"status": "START", "suite": "playforge_cloth_phase1_core"}))
	call_deferred("_run_all")


func _run_all() -> void:
	var native_ok: bool = ClothModifier3D.is_native_available()
	_check("native_extension_loaded", native_ok, "PlayForgeClothWorld registered=%s" % str(native_ok))
	if not native_ok:
		_finish()
		return

	await _test_lateral_continuity_vs_springbone()
	_test_tapered_capsule_edge_and_inside_collision()
	_test_backstop_barrier()
	_test_teleport_inertia_and_anchor()
	_test_moving_wind()
	_test_culling_and_skin_only_state()
	_test_determinism_and_snapshot()
	_finish()


func _finish() -> void:
	print("PFTEST " + JSON.stringify({
		"status": "SUMMARY",
		"pass": _pass_count,
		"fail": _fail_count,
	}))
	quit(1 if _fail_count > 0 else 0)


func _test_lateral_continuity_vs_springbone() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var spring_char := ClothCharacterBuilder.build_character("SpringChar", "springbone", Color.ORANGE, Color.RED, false, false)
	var pf_char := ClothCharacterBuilder.build_character("PFChar", "playforge", Color.CORNFLOWER_BLUE, Color.RED, false, false)
	holder.add_child(spring_char["root"])
	holder.add_child(pf_char["root"])
	# Allow SpringBoneSimulator3D deferred _update_joints() to initialize before synchronous stepping.
	await process_frame
	(spring_char["spring_sim"] as SpringBoneSimulator3D).reset()

	var rest_spring := ClothCharacterBuilder.capture_skirt_rest_lateral_lengths(spring_char)
	var rest_pf := ClothCharacterBuilder.capture_skirt_rest_lateral_lengths(pf_char)

	var pf_mod: ClothModifier3D = pf_char["skirt_modifier"]
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(1.0, 0.0, 0.0), 8.0, 0.2, 1.5, 0.0)
	pf_mod.set_shared_world(world)

	var spring_sim: SpringBoneSimulator3D = spring_char["spring_sim"]
	spring_sim.external_force = Vector3(2.2, 0.0, 0.0)

	var max_spring_lat := 0.0
	var max_pf_lat := 0.0
	for step_i in range(60):
		var t: float = float(step_i) * DT
		ClothCharacterBuilder.apply_animated_motion(spring_char, t, true)
		ClothCharacterBuilder.apply_animated_motion(pf_char, t, true)
		max_spring_lat = max(max_spring_lat, ClothCharacterBuilder.step_and_measure_skirt_lateral_stretch(spring_char, rest_spring, DT))
		max_pf_lat = max(max_pf_lat, ClothCharacterBuilder.step_and_measure_skirt_lateral_stretch(pf_char, rest_pf, DT))

	var diag: Dictionary = pf_mod.get_diagnostics()
	var detail := "spring_max_lat=%.1f%% pf_max_lat=%.1f%% backend=%s constraints=%d" % [
		max_spring_lat * 100.0,
		max_pf_lat * 100.0,
		String(diag.get("backend", "")),
		int(diag.get("constraint_count", 0)),
	]
	_check("lateral_continuity_vs_springbone", max_spring_lat > 0.45 and max_pf_lat < 0.36 and max_pf_lat < max_spring_lat * 0.55, detail)
	holder.queue_free()


func _test_tapered_capsule_edge_and_inside_collision() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var pf_char := ClothCharacterBuilder.build_character("CollisionChar", "playforge", Color.CORNFLOWER_BLUE, Color.RED, false, false)
	holder.add_child(pf_char["root"])
	var pf_mod: ClothModifier3D = pf_char["skirt_modifier"]
	pf_mod.iterations = 8
	pf_mod.substeps = 3
	pf_mod.edge_collision = true
	pf_mod.rebuild()

	var max_pen := 0.0
	for step_i in range(75):
		var t: float = float(step_i) * DT
		ClothCharacterBuilder.apply_animated_motion(pf_char, t, true)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(pf_char["skeleton"] as Skeleton3D, DT)
		var diag: Dictionary = pf_mod.get_diagnostics()
		max_pen = max(max_pen, float(diag.get("max_collider_penetration", 0.0)))

	_check("tapered_capsule_and_edge_collision", max_pen < 0.008, "max_penetration=%.5f m (vertices+edge_midpoints)" % max_pen)

	# Inside-sphere boundary test: keep all dynamic particles within R=0.55 sphere.
	var sk := Skeleton3D.new()
	sk.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	holder.add_child(sk)
	var b0 := sk.add_bone("R0")
	sk.set_bone_rest(b0, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0)))
	var b1 := sk.add_bone("R1")
	sk.set_bone_parent(b1, b0)
	sk.set_bone_rest(b1, Transform3D(Basis.IDENTITY, Vector3(0, -0.25, 0)))
	var b2 := sk.add_bone("R2")
	sk.set_bone_parent(b2, b1)
	sk.set_bone_rest(b2, Transform3D(Basis.IDENTITY, Vector3(0, -0.25, 0)))
	sk.reset_bone_poses()

	var inside_mod := ClothModifier3D.new()
	inside_mod.chain_bone_names = [PackedStringArray(["R0", "R1", "R2"])]
	inside_mod.enable_backstop = false
	inside_mod.end_bone_length = 0.25
	var bound_col := ClothCollider3D.new()
	bound_col.shape_type = ClothCollider3D.ShapeType.SPHERE
	bound_col.local_p0 = Vector3(0.0, 0.25, 0.0)
	bound_col.radius_0 = 0.42
	bound_col.inside = true
	inside_mod.add_child(bound_col)
	sk.add_child(inside_mod)

	var w: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	w.call("set_wind", Vector3(1.0, 0.0, 0.0), 30.0, 0.0, 1.0, 0.0)
	inside_mod.set_shared_world(w)

	for _i in range(40):
		sk.reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(sk, DT)

	var pts: PackedVector3Array = inside_mod.get_particle_positions()
	var max_dist := 0.0
	for i in range(1, pts.size()):
		max_dist = max(max_dist, pts[i].distance_to(Vector3(0.0, 0.25, 0.0)))
	_check("inside_collider_containment", max_dist <= 0.425, "max_dist_from_center=%.4f m (limit<=0.42)" % max_dist)
	holder.queue_free()


func _test_backstop_barrier() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	# Build two identical capes blown strongly forward (+Z, into torso).
	var cape_no_bs := ClothCharacterBuilder.build_character("CapeNoBS", "playforge", Color.BLUE, Color.RED, true, false)
	var cape_with_bs := ClothCharacterBuilder.build_character("CapeWithBS", "playforge", Color.BLUE, Color.RED, true, false)
	holder.add_child(cape_no_bs["root"])
	holder.add_child(cape_with_bs["root"])

	var mod_no: ClothModifier3D = cape_no_bs["cape_modifier"]
	var mod_yes: ClothModifier3D = cape_with_bs["cape_modifier"]
	# Remove torso collider immediately so ONLY backstop is being tested.
	for child in mod_no.get_children():
		mod_no.remove_child(child)
		child.queue_free()
	for child in mod_yes.get_children():
		mod_yes.remove_child(child)
		child.queue_free()

	mod_no.enable_backstop = false
	mod_yes.enable_backstop = true
	mod_yes.backstop_distance = 0.015
	mod_yes.backstop_radius = 0.40

	var wind_world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	wind_world.call("set_wind", Vector3(0.0, 0.0, 1.0), 18.0, 0.0, 1.0, 0.0)
	mod_no.set_shared_world(wind_world)
	mod_yes.set_shared_world(wind_world)

	var rest_pts: PackedVector3Array = mod_yes.get_particle_positions()
	for _i in range(45):
		(cape_no_bs["skeleton"] as Skeleton3D).reset_bone_poses()
		(cape_with_bs["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(cape_no_bs["skeleton"] as Skeleton3D, DT)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(cape_with_bs["skeleton"] as Skeleton3D, DT)

	var pts_no: PackedVector3Array = mod_no.get_particle_positions()
	var pts_yes: PackedVector3Array = mod_yes.get_particle_positions()
	var max_inward_no := 0.0
	var max_inward_yes := 0.0
	for i in range(pts_no.size()):
		max_inward_no = max(max_inward_no, pts_no[i].z - rest_pts[i].z)
		max_inward_yes = max(max_inward_yes, pts_yes[i].z - rest_pts[i].z)

	_check(
		"backstop_inward_barrier",
		max_inward_no > 0.15 and max_inward_yes < 0.045,
		"inward_without_bs=%.4f m inward_with_bs=%.4f m" % [max_inward_no, max_inward_yes]
	)
	holder.queue_free()


func _test_teleport_inertia_and_anchor() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	# 1. Teleport RESET mode: instant 100m jump + 180 deg turn => 0 explosion.
	var tp_char := ClothCharacterBuilder.build_character("TPChar", "playforge", Color.BLUE, Color.RED, true, false)
	holder.add_child(tp_char["root"])
	var cape_mod: ClothModifier3D = tp_char["cape_modifier"]
	cape_mod.teleport_distance = 1.5
	cape_mod.teleport_mode = ClothModifier3D.TeleportMode.RESET
	cape_mod.rebuild()

	for _i in range(20):
		(tp_char["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(tp_char["skeleton"] as Skeleton3D, DT)

	var root_node: Node3D = tp_char["root"]
	root_node.position = Vector3(100.0, 20.0, -80.0)
	root_node.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	(tp_char["skeleton"] as Skeleton3D).reset_bone_poses()
	ClothCharacterBuilder.step_skeleton_modifiers_sync(tp_char["skeleton"] as Skeleton3D, DT)

	var stats: Dictionary = cape_mod.get_last_stats()
	var pts_after_tp: PackedVector3Array = cape_mod.get_particle_positions()
	var max_dist_from_root := 0.0
	for p in pts_after_tp:
		max_dist_from_root = max(max_dist_from_root, p.distance_to(root_node.global_position + Vector3(0.0, 1.0, 0.0)))
	_check(
		"teleport_reset_no_explosion",
		bool(stats.get("teleported", false)) and max_dist_from_root < 1.5,
		"teleported=%s max_dist_from_char=%.4f m" % [str(stats.get("teleported", false)), max_dist_from_root]
	)

	# 2. Anchor frame test: moving platform at 20 m/s should keep cape calm.
	var platform := Node3D.new()
	platform.name = "MovingPlatform"
	holder.add_child(platform)
	var rider := ClothCharacterBuilder.build_character("AnchorRider", "playforge", Color.BLUE, Color.RED, true, false)
	platform.add_child(rider["root"])
	var rider_cape: ClothModifier3D = rider["cape_modifier"]
	rider_cape.anchor_node_path = rider_cape.get_path_to(platform)
	rider_cape.pose_stiffness = 0.25
	rider_cape.rebuild()
	rider_cape.reset_cloth()

	var rest_local_z: float = (platform.to_local(rider_cape.get_particle_positions()[4])).z
	for _i in range(30):
		platform.position += Vector3(0.0, 0.0, 20.0 * DT)
		(rider["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(rider["skeleton"] as Skeleton3D, DT)
	var after_local_z: float = (platform.to_local(rider_cape.get_particle_positions()[4])).z
	var anchor_drift: float = abs(after_local_z - rest_local_z)
	_check("anchor_platform_no_blowback", anchor_drift < 0.03, "local_z_drift_at_20m_s=%.5f m" % anchor_drift)
	holder.queue_free()


func _test_moving_wind() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var runner := ClothCharacterBuilder.build_character("RunnerChar", "playforge", Color.BLUE, Color.RED, true, false)
	holder.add_child(runner["root"])
	var cape_mod: ClothModifier3D = runner["cape_modifier"]
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(1.0, 0.0, 0.0), 0.0, 0.0, 1.0, 0.85)
	cape_mod.set_shared_world(world)
	cape_mod.pose_stiffness = 0.05
	cape_mod.world_inertia = 0.9
	cape_mod.rebuild()

	var char_root: Node3D = runner["root"]
	var rest_tip_z_rel: float = cape_mod.get_particle_positions()[4].z - char_root.position.z
	for _i in range(40):
		char_root.position.z += 6.0 * DT # Running forward (+Z) at 6 m/s.
		(runner["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(runner["skeleton"] as Skeleton3D, DT)
	var run_tip_z_rel: float = cape_mod.get_particle_positions()[4].z - char_root.position.z
	var backward_billow: float = rest_tip_z_rel - run_tip_z_rel
	_check("moving_wind_cape_billow", backward_billow > 0.08 and backward_billow < 0.90, "backward_billow=%.4f m at 6 m/s" % backward_billow)
	holder.queue_free()


func _test_culling_and_skin_only_state() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("configure_worker_pool", 4)
	world.call("set_wind", Vector3(1.0, 0.0, 0.0), 10.0, 0.2, 1.5, 0.0)

	var ids := PackedInt32Array()
	var skels: Array = []
	var positions := [
		Vector3(0.0, 0.0, -8.0),   # visible
		Vector3(1.5, 0.0, -12.0),  # visible
		Vector3(0.0, 0.0, -60.0),  # culled by distance (>35m)
		Vector3(0.0, 0.0, 10.0),   # culled by frustum (behind camera)
	]
	for i in range(positions.size()):
		var ch := ClothCharacterBuilder.build_character("CullChar_%d" % i, "playforge", Color.BLUE, Color.RED, false, false)
		(ch["root"] as Node3D).position = positions[i]
		holder.add_child(ch["root"])
		var mod: ClothModifier3D = ch["skirt_modifier"]
		mod.managed_externally = true
		mod.cull_distance = 35.0
		mod.set_shared_world(world)
		ids.append(mod.get_instance_id_cloth())
		skels.append(ch["skeleton"])

	var stats: Dictionary = world.call(
		"step_batch_parallel",
		DT,
		ids,
		skels,
		true,
		Vector3.ZERO,
		Vector3(0.0, 0.0, -1.0),
		0.5
	)
	var sim_n := int(stats.get("simulated_count", -1))
	var cull_n := int(stats.get("culled_count", -1))
	_check("distance_and_frustum_culling", sim_n == 2 and cull_n == 2, "simulated=%d culled=%d" % [sim_n, cull_n])

	# SKIN_ONLY state switch check: should lock back to animated pose even under wind.
	world.call("set_instance_state", ids[0], ClothModifier3D.SimState.SKIN_ONLY)
	var rest_rot: Quaternion = (skels[0] as Skeleton3D).get_bone_pose_rotation(7)
	world.call("step_instance", ids[0], DT, skels[0], Transform3D.IDENTITY, false, false)
	var after_rot: Quaternion = (skels[0] as Skeleton3D).get_bone_pose_rotation(7)
	var ang_err: float = rest_rot.angle_to(after_rot)
	_check("skin_only_lod_state", ang_err < 1e-4, "skin_only_rot_err=%.6f rad" % ang_err)
	holder.queue_free()


func _test_determinism_and_snapshot() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var ch := ClothCharacterBuilder.build_character("DetChar", "playforge", Color.BLUE, Color.RED, true, false)
	holder.add_child(ch["root"])
	var mod: ClothModifier3D = ch["skirt_modifier"]
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.8, 0.1, 0.6), 7.5, 0.35, 1.8, 0.3)
	mod.set_shared_world(world)

	var snap_20 := PackedByteArray()
	for step_i in range(40):
		ClothCharacterBuilder.apply_animated_motion(ch, float(step_i) * DT, true)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
		if step_i == 19:
			snap_20 = mod.save_cloth_state()

	var pts_run1: PackedVector3Array = mod.get_particle_positions()
	var restored: bool = mod.restore_cloth_state(snap_20)
	for step_i in range(20, 40):
		ClothCharacterBuilder.apply_animated_motion(ch, float(step_i) * DT, true)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
	var pts_run2: PackedVector3Array = mod.get_particle_positions()

	var max_diff := 0.0
	for i in range(pts_run1.size()):
		max_diff = max(max_diff, pts_run1[i].distance_to(pts_run2[i]))

	_check(
		"determinism_and_snapshot_restore",
		restored and snap_20.size() > 0 and max_diff < 1e-6,
		"snap_bytes=%d restored=%s max_diff=%.8f m" % [snap_20.size(), str(restored), max_diff]
	)
	holder.queue_free()
