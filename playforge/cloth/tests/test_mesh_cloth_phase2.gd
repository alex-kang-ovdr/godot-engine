extends SceneTree

const MeshLab := preload("res://demo/mesh_cloth_lab.gd")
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
	print("PFTEST " + JSON.stringify({"status": "START", "suite": "playforge_cloth_phase2_mesh_cloth"}))
	call_deferred("_run_all")


func _run_all() -> void:
	if not MeshClothModifier3D.is_native_available():
		_check("native_available", false, "PlayForgeClothWorld missing")
		_finish()
		return

	_test_proxy_reduction_and_render_binding()
	_test_dihedral_bend_resistance()
	_test_geodesic_lra_anti_stretch()
	_test_skinned_fixed_and_backstop()
	_test_mask_texture_import_and_3d_brush_paint()
	_test_lod_teleport_culling_and_snapshot()
	_test_mesh_cloth_crowd_50_chars()
	_finish()


func _finish() -> void:
	print("PFTEST " + JSON.stringify({"status": "SUMMARY", "pass": _pass_count, "fail": _fail_count}))
	quit(1 if _fail_count > 0 else 0)


func _test_proxy_reduction_and_render_binding() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var ch := MeshLab.build_mesh_cloth_character("ProxyChar", 0.55, 0.085, Color.BLUE, Color.RED, false)
	holder.add_child(ch["root"])
	var cape_mod: MeshClothModifier3D = ch["cape_mod"]
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(1.0, 0.0, -0.4).normalized(), 8.0, 0.25, 1.5, 0.0)
	cape_mod.set_shared_world(world)

	var rest_verts := cape_mod.get_render_vertices()
	for _i in range(30):
		(ch["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
	var deformed_verts := cape_mod.get_render_vertices()

	var diag: Dictionary = cape_mod.get_diagnostics()
	var rv := int(diag.get("render_vertex_count", 0))
	var pv := int(diag.get("proxy_vertex_count", 0))
	var red := float(diag.get("reduction_ratio", 0.0))
	var max_disp := 0.0
	for i in range(min(rest_verts.size(), deformed_verts.size())):
		max_disp = maxf(max_disp, rest_verts[i].distance_to(deformed_verts[i]))

	var ok := (
		rv == 2500 and pv > 20 and pv < 350 and red > 0.85 and
		deformed_verts.size() == 2500 and max_disp > 0.08 and bool(diag.get("buffer_ready", false))
	)
	_check(
		"proxy_reduction_and_render_binding",
		ok,
		"render=%d proxy=%d reduction=%.1f%% bends=%d lra=%d max_disp=%.4f m buffer_ready=%s" % [
			rv, pv, red * 100.0,
			int(diag.get("dihedral_bend_count", 0)),
			int(diag.get("lra_count", 0)),
			max_disp,
			str(diag.get("buffer_ready", false)),
		]
	)
	holder.queue_free()


func _build_cantilever_sheet(p_bend_stiffness: float) -> Dictionary:
	var root_n := Node3D.new()
	var sk := Skeleton3D.new()
	sk.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	root_n.add_child(sk)
	var b0 := ClothCharacterBuilder._add_bone(sk, "Root", -1, Vector3.ZERO)
	sk.reset_bone_poses()

	var cols := 8
	var rows := 8
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for r in range(rows):
		var z := float(r) * 0.12
		for c in range(cols):
			var x := (float(c) - 3.5) * 0.12
			verts.append(Vector3(x, 1.0, z))
			normals.append(Vector3.UP)
			uvs.append(Vector2(float(c) / float(cols - 1), float(r) / float(rows - 1)))
	for r in range(rows - 1):
		for c in range(cols - 1):
			var v00 := r * cols + c
			var v10 := r * cols + c + 1
			var v01 := (r + 1) * cols + c
			var v11 := (r + 1) * cols + c + 1
			indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mi := MeshInstance3D.new()
	mi.name = "SheetMesh"
	mi.mesh = mesh
	sk.add_child(mi)

	var cd := ClothData.new()
	cd.initialize_for_mesh(mesh, 0, ClothData.VertexState.MOVE, 0.0, 0.0, 1.0)
	# Clamp first 2 rows horizontally so bending torque acts across row 1->2->...->7.
	for r in range(2):
		for c in range(cols):
			cd.vertex_states[r * cols + c] = int(ClothData.VertexState.FIXED)

	var mod := MeshClothModifier3D.new()
	mod.target_mesh_path = NodePath("../SheetMesh")
	mod.cloth_data = cd
	mod.reduction_cell_size = 0.0
	mod.bend_stiffness = p_bend_stiffness
	mod.stretch_stiffness = 0.99
	mod.pose_stiffness = 0.0
	mod.enable_backstop = false
	mod.iterations = 8
	mod.substeps = 2
	sk.add_child(mod)
	return {"root": root_n, "skeleton": sk, "mod": mod, "tip_idx": (rows - 1) * cols + 3, "b0": b0}


func _test_dihedral_bend_resistance() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var soft := _build_cantilever_sheet(0.01)
	var stiff := _build_cantilever_sheet(0.95)
	holder.add_child(soft["root"])
	holder.add_child(stiff["root"])

	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	(soft["mod"] as MeshClothModifier3D).set_shared_world(world)
	(stiff["mod"] as MeshClothModifier3D).set_shared_world(world)

	for _i in range(45):
		ClothCharacterBuilder.step_skeleton_modifiers_sync(soft["skeleton"] as Skeleton3D, DT)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(stiff["skeleton"] as Skeleton3D, DT)

	var soft_tip_y: float = (soft["mod"] as MeshClothModifier3D).get_render_vertices()[int(soft["tip_idx"])].y
	var stiff_tip_y: float = (stiff["mod"] as MeshClothModifier3D).get_render_vertices()[int(stiff["tip_idx"])].y
	var soft_ang: float = float((soft["mod"] as MeshClothModifier3D).get_diagnostics().get("mean_dihedral_angle_deg", 0.0))
	var stiff_ang: float = float((stiff["mod"] as MeshClothModifier3D).get_diagnostics().get("mean_dihedral_angle_deg", 0.0))

	var ok := (stiff_tip_y > soft_tip_y + 0.08) and (stiff_ang < soft_ang * 0.70)
	_check(
		"dihedral_bend_resistance",
		ok,
		"soft_tip_y=%.4f m (bend_deg=%.1f) vs stiff_tip_y=%.4f m (bend_deg=%.1f)" % [soft_tip_y, soft_ang, stiff_tip_y, stiff_ang]
	)
	holder.queue_free()


func _test_geodesic_lra_anti_stretch() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var ch := MeshLab.build_mesh_cloth_character("LRAChar", 0.3, 0.09, Color.BLUE, Color.RED, false)
	holder.add_child(ch["root"])
	var cape_mod: MeshClothModifier3D = ch["cape_mod"]
	cape_mod.gravity = 35.0
	cape_mod.stretch_stiffness = 0.45 # Deliberately stretchy edges so LRA must clamp over-elongation.
	cape_mod.lra_max_ratio = 1.03
	cape_mod.use_geodesic_lra = true
	cape_mod.rebuild()

	for _i in range(45):
		(ch["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)

	var diag: Dictionary = cape_mod.get_diagnostics()
	var lra_r: float = float(diag.get("max_lra_stretch_ratio", 99.0))
	var lra_n: int = int(diag.get("lra_count", 0))
	_check("geodesic_lra_anti_stretch", lra_n > 20 and lra_r <= 1.035, "lra_count=%d max_lra_stretch_ratio=%.4f (limit<=1.035)" % [lra_n, lra_r])
	holder.queue_free()


func _test_skinned_fixed_and_backstop() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var ch_no := MeshLab.build_mesh_cloth_character("MeshNoBS", 0.4, 0.09, Color.BLUE, Color.RED, false)
	var ch_yes := MeshLab.build_mesh_cloth_character("MeshWithBS", 0.4, 0.09, Color.BLUE, Color.RED, false)
	holder.add_child(ch_no["root"])
	holder.add_child(ch_yes["root"])

	var mod_no: MeshClothModifier3D = ch_no["cape_mod"]
	var mod_yes: MeshClothModifier3D = ch_yes["cape_mod"]
	for c in mod_no.get_children():
		mod_no.remove_child(c)
		c.queue_free()
	for c in mod_yes.get_children():
		mod_yes.remove_child(c)
		c.queue_free()

	mod_no.enable_backstop = false
	mod_yes.enable_backstop = true
	mod_yes.backstop_distance = 0.015
	mod_yes.backstop_radius = 0.40

	var w: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	w.call("set_wind", Vector3(0.0, 0.0, 1.0), 18.0, 0.0, 1.0, 0.0) # Strong wind straight into back (+Z).
	mod_no.set_shared_world(w)
	mod_yes.set_shared_world(w)

	var rest_verts := mod_yes.get_render_vertices()
	for _i in range(45):
		(ch_no["skeleton"] as Skeleton3D).reset_bone_poses()
		(ch_yes["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch_no["skeleton"] as Skeleton3D, DT)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch_yes["skeleton"] as Skeleton3D, DT)

	var v_no := mod_no.get_render_vertices()
	var v_yes := mod_yes.get_render_vertices()
	var max_in_no := 0.0
	var max_in_yes := 0.0
	for i in range(v_no.size()):
		max_in_no = maxf(max_in_no, v_no[i].z - rest_verts[i].z)
		max_in_yes = maxf(max_in_yes, v_yes[i].z - rest_verts[i].z)

	# Also verify skinned FIXED top hem follows animated Spine rotation.
	var sk_yes: Skeleton3D = ch_yes["skeleton"]
	sk_yes.reset_bone_poses()
	sk_yes.set_bone_pose_rotation(int(ch_yes["spine"]), Quaternion(Vector3.UP, 0.55))
	ClothCharacterBuilder.step_skeleton_modifiers_sync(sk_yes, DT)
	var v_rot := mod_yes.get_render_vertices()
	var top_moved := v_rot[0].distance_to(rest_verts[0])

	_check(
		"skinned_fixed_and_backstop_barrier",
		max_in_no > 0.14 and max_in_yes < 0.04 and top_moved > 0.08,
		"inward_no_bs=%.4f m inward_with_bs=%.4f m fixed_hem_skin_follow=%.4f m" % [max_in_no, max_in_yes, top_moved]
	)
	holder.queue_free()


func _test_mask_texture_import_and_3d_brush_paint() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var ch := MeshLab.build_mesh_cloth_character("PaintChar", 0.3, 0.09, Color.BLUE, Color.RED, false)
	holder.add_child(ch["root"])
	var cape_mod: MeshClothModifier3D = ch["cape_mod"]
	var cape_mi: MeshInstance3D = ch["cape_mi"]

	# 1. Synthesize a 32x32 RGBA mask texture: top 25% R=0 (FIXED), bottom 75% R=1 (MOVE), G=0.4, B=0.3, A=0.9.
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in range(32):
		var is_top := y < 8
		var col := Color(0.0 if is_top else 1.0, 0.4, 0.3, 0.9)
		for x in range(32):
			img.set_pixel(x, y, col)

	var cd := ClothData.new()
	var import_ok := cd.import_from_mask_texture(cape_mi.mesh, 0, img, 0.5, 0.05)
	var fixed_after_import := 0
	for s in cd.vertex_states:
		if s == ClothData.VertexState.FIXED:
			fixed_after_import += 1

	cape_mod.cloth_data = cd
	var w: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	w.call("set_wind", Vector3(1.0, 0.0, 0.0), 12.0, 0.0, 1.0, 0.0)
	cape_mod.set_shared_world(w)

	# 2. Apply 3D sphere brush paint on bottom hem center to pin it FIXED!
	var rest_verts := cape_mod.get_original_rest_vertices()
	var hem_idx: int = 49 * 50 + 25
	var hem_world: Vector3 = cape_mi.global_transform * rest_verts[hem_idx]
	var painted_count := cd.paint_sphere(rest_verts, cape_mi.global_transform, hem_world, 0.16, "state", float(ClothData.VertexState.FIXED))
	var sync_ok := cape_mod.sync_masks_from_cloth_data()
	cape_mod.reset_cloth()

	var before_hem := cape_mod.get_render_vertices()[hem_idx]
	for _i in range(30):
		(ch["skeleton"] as Skeleton3D).reset_bone_poses()
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
	var after_hem := cape_mod.get_render_vertices()[hem_idx]
	var hem_drift := before_hem.distance_to(after_hem)

	var ok := import_ok and fixed_after_import > 400 and painted_count > 20 and sync_ok and hem_drift < 0.015
	_check(
		"mask_texture_import_and_3d_brush_paint",
		ok,
		"import_fixed=%d brush_painted=%d pinned_hem_drift=%.5f m" % [fixed_after_import, painted_count, hem_drift]
	)
	holder.queue_free()


func _test_lod_teleport_culling_and_snapshot() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var ch := MeshLab.build_mesh_cloth_character("StateChar", 0.5, 0.09, Color.BLUE, Color.RED, false)
	holder.add_child(ch["root"])
	var cape_mod: MeshClothModifier3D = ch["cape_mod"]
	var cape_mi: MeshInstance3D = ch["cape_mi"]
	var w: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	w.call("set_wind", Vector3(0.8, 0.0, -0.5).normalized(), 8.0, 0.3, 1.5, 0.25)
	cape_mod.set_shared_world(w)

	# 1. Snapshot save/restore determinism (0.00000000 m error).
	var snap := PackedByteArray()
	for i in range(30):
		ClothCharacterBuilder.apply_animated_motion(ch, float(i) * DT, true)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
		if i == 14:
			snap = cape_mod.save_cloth_state()
	var run1 := cape_mod.get_render_vertices()
	var restored := cape_mod.restore_cloth_state(snap)
	for i in range(15, 30):
		ClothCharacterBuilder.apply_animated_motion(ch, float(i) * DT, true)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
	var run2 := cape_mod.get_render_vertices()
	var max_det_diff := 0.0
	for i in range(run1.size()):
		max_det_diff = maxf(max_det_diff, run1[i].distance_to(run2[i]))

	# 2. Teleport auto-reset.
	var root_n: Node3D = ch["root"]
	root_n.position = Vector3(120.0, 10.0, -60.0)
	root_n.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	(ch["skeleton"] as Skeleton3D).reset_bone_poses()
	ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
	var tp_ok := bool(cape_mod.get_last_stats().get("teleported", false))

	# 3. SIMULATE -> SKIN_ONLY LOD switch restores GPU skin with 0.000 ms CPU solve.
	cape_mod.sim_state = MeshClothModifier3D.SimState.SKIN_ONLY
	ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
	var skin_only_ok := (cape_mi.skin != null) and (float(cape_mod.get_last_stats().get("solve_ms", 1.0)) == 0.0)

	_check(
		"lod_teleport_and_snapshot_determinism",
		restored and max_det_diff < 1e-6 and tp_ok and skin_only_ok,
		"snap_bytes=%d det_diff=%.8f m teleported=%s skin_only_gpu_restored=%s" % [snap.size(), max_det_diff, str(tp_ok), str(skin_only_ok)]
	)
	holder.queue_free()


func _percentile(p_arr: Array, p_q: float) -> float:
	if p_arr.is_empty():
		return 0.0
	return float(p_arr[clampi(int(round(float(p_arr.size() - 1) * p_q)), 0, p_arr.size() - 1)])


func _test_mesh_cloth_crowd_50_chars() -> void:
	const CHARS := 50
	var holder := Node3D.new()
	root.add_child(holder)

	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(1.0, 0.0, -0.3).normalized(), 6.0, 0.3, 1.5, 0.25)

	var ids := PackedInt32Array()
	var skels: Array = []
	var xforms: Array = []
	var total_render_verts := 0
	var total_proxy_verts := 0

	for i in range(CHARS):
		var ch := MeshLab.build_mesh_cloth_character("MC_%d" % i, 0.55, 0.095, Color.BLUE, Color.RED, false)
		var z_pos := -float(i % 10) * 2.0 - (4.0 if i < 25 else 45.0)
		(ch["root"] as Node3D).position = Vector3(float(i % 10 - 5) * 1.5, 0.0, z_pos)
		holder.add_child(ch["root"])
		var cape_mod: MeshClothModifier3D = ch["cape_mod"]
		cape_mod.managed_externally = true
		cape_mod.cull_distance = 35.0
		cape_mod.set_shared_world(world)
		var diag: Dictionary = cape_mod.get_diagnostics()
		total_render_verts += int(diag.get("render_vertex_count", 0))
		total_proxy_verts += int(diag.get("proxy_vertex_count", 0))
		ids.append(cape_mod.get_mesh_instance_id_cloth())
		skels.append(ch["skeleton"])
		xforms.append((ch["skeleton"] as Skeleton3D).global_transform)

	# 1T vs 8T vs 8T+Culling (50% visible).
	world.call("configure_worker_pool", 1)
	var t1_arr: Array = []
	for tick in range(30):
		var st: Dictionary = world.call("step_mesh_batch_parallel", DT, ids, skels, xforms, false, Vector3.ZERO, Vector3(0, 0, -1), 0.0, false)
		if tick >= 10:
			t1_arr.append(float(st["worker_ms"]))
	t1_arr.sort()

	world.call("configure_worker_pool", 8)
	var t8_total: Array = []
	var t8_worker: Array = []
	for tick in range(40):
		var st: Dictionary = world.call("step_mesh_batch_parallel", DT, ids, skels, xforms, false, Vector3.ZERO, Vector3(0, 0, -1), 0.0, false)
		if tick >= 10:
			t8_total.append(float(st["total_ms"]))
			t8_worker.append(float(st["worker_ms"]))
	t8_total.sort()
	t8_worker.sort()

	var tc_total: Array = []
	var sim_n := 0
	var cull_n := 0
	for tick in range(30):
		var st: Dictionary = world.call("step_mesh_batch_parallel", DT, ids, skels, xforms, true, Vector3.ZERO, Vector3(0, 0, -1), -0.5, false)
		if tick >= 10:
			tc_total.append(float(st["total_ms"]))
			sim_n = int(st["simulated_count"])
			cull_n = int(st["culled_count"])
	tc_total.sort()

	var p1 := _percentile(t1_arr, 0.5)
	var p8_tot := _percentile(t8_total, 0.5)
	var p8_w := _percentile(t8_worker, 0.5)
	var pc_tot := _percentile(tc_total, 0.5)
	var speedup := p1 / maxf(0.001, p8_w)

	var ok := (total_render_verts == 125000) and (speedup > 2.5) and (sim_n == 25) and (cull_n == 25)
	_check(
		"mesh_cloth_crowd_50_chars_125k_verts",
		ok,
		"%d chars (%d render -> %d proxy verts) | 1T solve=%.3fms | 8T total=%.3fms solve=%.3fms (%.2fx speedup) | 8T+Cull(25/25)=%.3fms" % [
			CHARS, total_render_verts, total_proxy_verts, p1, p8_tot, p8_w, speedup, pc_tot
		]
	)
	holder.queue_free()
