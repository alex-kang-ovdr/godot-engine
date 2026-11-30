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
	print("PFTEST " + JSON.stringify({"status": "START", "suite": "playforge_cloth_phase3_unified_static_skeletal"}))
	call_deferred("_run_all")


func _run_all() -> void:
	if not PlayForgeCloth3D.is_native_available():
		_check("native_available", false, "PlayForgeClothWorld missing")
		_finish()
		return

	_test_1_static_zero_skeleton_and_vertex_color()
	_test_2_static_uv_seam_weld_zero_tearing()
	_test_3_static_multi_section_rigid_and_bypass()
	_test_4_static_sim_to_display_thickness_and_explode()
	_test_5_floating_island_auto_bind()
	_test_6_stitch_constraints_double_layer()
	_test_7_transfer_motion_ramp_fixup_dt_and_friction()
	_test_8_skeletal_multi_section_gpu_rigid_and_skin_bindpose()
	_test_9_skeletal_sim_to_display_and_snapshot_determinism()
	_test_10_mixed_static_skeletal_crowd_50_parallel()
	_finish()


func _finish() -> void:
	print("PFTEST " + JSON.stringify({"status": "SUMMARY", "pass": _pass_count, "fail": _fail_count}))
	quit(1 if _fail_count > 0 else 0)


func _test_1_static_zero_skeleton_and_vertex_color() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_static_vertex_color_flag("T1_Flag", 14, 9)
	holder.add_child(st["root"])
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.4, 0.0, 1.0).normalized(), 9.0, 0.25, 1.5, 0.0)
	cloth.set_shared_world(world)

	var rest_v := cloth.get_render_vertices(1)
	for _i in range(45):
		cloth.step_simulation(DT, true)
	var after_v := cloth.get_render_vertices(1)

	var cols: int = st["cols"]
	var rows: int = st["rows"]
	var max_fixed_drift := 0.0
	var max_free_disp := 0.0
	for r in range(rows):
		var fixed_i := r * cols + 0
		var free_i := r * cols + (cols - 1)
		max_fixed_drift = maxf(max_fixed_drift, rest_v[fixed_i].distance_to(after_v[fixed_i]))
		max_free_disp = maxf(max_free_disp, rest_v[free_i].distance_to(after_v[free_i]))

	var ok := (not cloth.is_skeletal_mesh()) and (max_fixed_drift < 1e-4) and (max_free_disp > 0.12)
	_check(
		"static_zero_skeleton_and_vertex_color",
		ok,
		"is_skeletal=%s fixed_drift=%.6f m free_disp=%.4f m" % [str(cloth.is_skeletal_mesh()), max_fixed_drift, max_free_disp]
	)
	holder.queue_free()


func _test_2_static_uv_seam_weld_zero_tearing() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_static_uv_seam_curtain("T2_Curtain", 8, 12)
	holder.add_child(st["root"])
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.3, 0.0, 1.0).normalized(), 10.0, 0.3, 1.8, 0.0)
	cloth.set_shared_world(world)

	for _i in range(50):
		cloth.step_simulation(DT, true)

	var verts := cloth.get_render_vertices(1)
	var max_seam_gap := 0.0
	for pair in st["seam_pairs"]:
		var p: Vector2i = pair
		max_seam_gap = maxf(max_seam_gap, verts[p.x].distance_to(verts[p.y]))

	var diag := cloth.get_diagnostics(1)
	var ok := (max_seam_gap < 0.0005) and (int(diag.get("proxy_vertex_count", 0)) < int(diag.get("render_vertex_count", 0)))
	_check(
		"static_uv_seam_weld_zero_tearing",
		ok,
		"max_seam_gap=%.6f m render=%d proxy=%d" % [max_seam_gap, int(diag.get("render_vertex_count", 0)), int(diag.get("proxy_vertex_count", 0))]
	)
	holder.queue_free()


func _test_3_static_multi_section_rigid_and_bypass() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_static_uv_seam_curtain("T3_SplitProxy")
	holder.add_child(st["root"])
	var mi: MeshInstance3D = st["mi"]
	var orig_mesh: Mesh = mi.mesh
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	cloth.rebuild()
	cloth.step_simulation(DT, true)

	# Source MI should now hold ONLY the 1 RIGID surface (CurtainRod); cloth renders via internal proxy.
	var rigid_surf_count := mi.mesh.get_surface_count()
	cloth.sim_state = PlayForgeCloth3D.SimState.BYPASS
	var bypass_st := cloth.step_simulation(DT, true)
	var restored_ok := (mi.mesh == orig_mesh) and (float(bypass_st.get("solve_ms", 1.0)) == 0.0)

	var ok := (rigid_surf_count == 1) and restored_ok
	_check(
		"static_multi_section_rigid_and_bypass",
		ok,
		"rigid_surfaces_on_source=%d bypass_restored_orig=%s bypass_solve_ms=%.3f" % [rigid_surf_count, str(mi.mesh == orig_mesh), float(bypass_st.get("solve_ms", -1.0))]
	)
	holder.queue_free()


func _test_4_static_sim_to_display_thickness_and_explode() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_static_sim_to_display_cloak("T4_SimDisplay")
	holder.add_child(st["root"])
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.2, 0.0, 1.0).normalized(), 8.5, 0.2, 1.4, 0.0)
	cloth.set_shared_world(world)

	var rest_disp := cloth.get_render_vertices(1)
	for _i in range(45):
		cloth.step_simulation(DT, true)
	var def_disp := cloth.get_render_vertices(1)

	var front_count: int = st["front_count"]
	var orig_thick: float = st["thickness"]
	var max_disp := 0.0
	var sum_thick := 0.0
	for i in range(front_count):
		max_disp = maxf(max_disp, rest_disp[i].distance_to(def_disp[i]))
		sum_thick += def_disp[i].distance_to(def_disp[front_count + i])
	var avg_thick := sum_thick / float(front_count)

	# Verify Explode Preview expands front-back distance cleanly.
	cloth.cloth_asset.sections[1].explode_preview_offset = 0.05
	cloth.sync_config_live()
	var exp_disp := cloth.get_render_vertices(1)
	var sum_exp_thick := 0.0
	for i in range(front_count):
		sum_exp_thick += exp_disp[i].distance_to(exp_disp[front_count + i])
	var avg_exp_thick := sum_exp_thick / float(front_count)

	var ok := (max_disp > 0.12) and (absf(avg_thick - orig_thick) < 0.008) and (avg_exp_thick > avg_thick + 0.07)
	_check(
		"static_sim_to_display_thickness_and_explode",
		ok,
		"disp=%.4f m thick=%.4f m (target %.4f) exploded=%.4f m" % [max_disp, avg_thick, orig_thick, avg_exp_thick]
	)
	holder.queue_free()


func _test_5_floating_island_auto_bind() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_static_sim_to_display_cloak("T5_Floating")
	holder.add_child(st["root"])
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.0, 0.0, 1.0), 7.0, 0.2, 1.2, 0.0)
	cloth.set_shared_world(world)

	var diag := cloth.get_diagnostics(0)
	var flt_count := int(diag.get("floating_island_count", 0))
	var rest_v := cloth.get_render_vertices(0)
	var badge_idx: int = st["badge_start"]

	for _i in range(60):
		cloth.step_simulation(DT, true)
	var after_v := cloth.get_render_vertices(0)

	# Badge should move forward with wind (+Z) and NOT plummet below y=0 under gravity!
	var badge_y_drop: float = rest_v[badge_idx].y - after_v[badge_idx].y
	var badge_z_move: float = after_v[badge_idx].z - rest_v[badge_idx].z
	var ok := (flt_count == 4) and (badge_y_drop < 0.25) and (badge_z_move > 0.08)
	_check(
		"floating_island_auto_bind",
		ok,
		"floating_verts=%d badge_y_drop=%.4f m badge_z_move=%.4f m" % [flt_count, badge_y_drop, badge_z_move]
	)
	holder.queue_free()


func _build_double_layer_sheet(p_stitch_overlap: float) -> Dictionary:
	var mesh := ArrayMesh.new()
	var cols := 7
	var rows := 7
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	# Two overlapping cloth panels separated by 0.02 m:
	# Layer 0 is pinned on its LEFT edge (c==0), Layer 1 is pinned on its RIGHT edge (c==cols-1).
	# Under wind + gravity, unstitched panels billow apart dramatically; stitched panels stay sewn together!
	for layer in range(2):
		var off := verts.size()
		var z := 0.0 if layer == 0 else 0.02
		for r in range(rows):
			var y := 1.5 - float(r) * 0.14
			for c in range(cols):
				var x := (float(c) - 3.0) * 0.14
				verts.append(Vector3(x, y, z))
				norms.append(Vector3(0.0, 0.0, 1.0))
				var pinned: bool = (c == 0) if layer == 0 else (c == cols - 1)
				colors.append(Color(1.0, 1.0, 1.0, 0.0 if pinned else 1.0))
		for r in range(rows - 1):
			for c in range(cols - 1):
				var v00 := off + r * cols + c
				var v10 := v00 + 1
				var v01 := v00 + cols
				var v11 := v01 + 1
				indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = colors
	arr[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("Cotton")
	asset.solver_profile.enable_backstop = false
	asset.solver_profile.stitch_overlap_distance = p_stitch_overlap
	asset.solver_profile.stitch_allowed_distance = 0.022
	asset.solver_profile.stitch_stiffness = 0.98
	asset.solver_profile.iterations = 8
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.SIM_AND_RENDER)
	asset.sections[0].use_vertex_color_import = true
	asset.sections[0].seam_weld_epsilon = 0.002

	var cloth := PlayForgeCloth3D.new()
	cloth.cloth_asset = asset
	cloth.managed_externally = true
	mi.add_child(cloth)
	return {"mi": mi, "cloth": cloth, "layer_verts": cols * rows, "cols": cols, "rows": rows}


func _test_6_stitch_constraints_double_layer() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var unstitched := _build_double_layer_sheet(0.0)
	var stitched := _build_double_layer_sheet(0.035)
	holder.add_child(unstitched["mi"])
	holder.add_child(stitched["mi"])

	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.0, 0.0, 1.0), 12.0, 0.1, 1.0, 0.0)
	var cu: PlayForgeCloth3D = unstitched["cloth"]
	var cs: PlayForgeCloth3D = stitched["cloth"]
	cu.set_shared_world(world)
	cs.set_shared_world(world)

	for _i in range(45):
		cu.step_simulation(DT, false)
		cs.step_simulation(DT, false)

	var lv: int = stitched["layer_verts"]
	var cols: int = stitched["cols"]
	var rows: int = stitched["rows"]
	var vu := cu.get_render_vertices(0)
	var vs := cs.get_render_vertices(0)
	var max_gap_u := 0.0
	var max_gap_s := 0.0
	# Measure interior overlapping movable vertices (excluding left/right pinned border columns).
	for r in range(rows):
		for c in range(1, cols - 1):
			var idx := r * cols + c
			max_gap_u = maxf(max_gap_u, vu[idx].distance_to(vu[lv + idx]))
			max_gap_s = maxf(max_gap_s, vs[idx].distance_to(vs[lv + idx]))
	var diag_s := cs.get_diagnostics(0)

	var ok := (int(diag_s.get("stitch_count", 0)) >= 30) and (max_gap_s < 0.045) and (max_gap_s < max_gap_u * 0.35)
	_check(
		"stitch_constraints_double_layer",
		ok,
		"stitch_count=%d stitched_max_gap=%.4f m vs unstitched=%.4f m" % [int(diag_s.get("stitch_count", 0)), max_gap_s, max_gap_u]
	)
	holder.queue_free()


func _build_horizontal_draped_sheet(p_friction: float) -> Dictionary:
	var mesh := ArrayMesh.new()
	var cols := 9
	var rows := 9
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var indices := PackedInt32Array()
	for r in range(rows):
		var z := (float(r) - 4.0) * 0.08
		for c in range(cols):
			var x := (float(c) - 4.0) * 0.08
			verts.append(Vector3(x, 0.56, z))
			norms.append(Vector3.UP)
	for r in range(rows - 1):
		for c in range(cols - 1):
			var v00 := r * cols + c
			var v10 := v00 + 1
			var v01 := v00 + cols
			var v11 := v01 + 1
			indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("Cotton")
	asset.solver_profile.enable_backstop = false
	asset.solver_profile.pose_stiffness = 0.0
	asset.solver_profile.contact_friction = p_friction
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.SIM_AND_RENDER)

	var cloth := PlayForgeCloth3D.new()
	cloth.cloth_asset = asset
	cloth.managed_externally = true
	mi.add_child(cloth)

	var col := ClothCollider3D.new()
	col.shape_type = ClothCollider3D.ShapeType.SPHERE
	col.radius_0 = 0.50
	col.friction = p_friction
	col.position = Vector3(0.0, 0.0, 0.0)
	cloth.add_child(col)
	return {"mi": mi, "cloth": cloth, "collider": col}


func _test_7_transfer_motion_ramp_fixup_dt_and_friction() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	# 7A: Variable timestep hitch (dt = 0.25s) + TransferMotion 2-point ramp stability.
	var flag_no_ramp := UnifiedClothBuilder.build_static_vertex_color_flag("T7_NoRamp", 10, 6)
	var flag_ramp := UnifiedClothBuilder.build_static_vertex_color_flag("T7_Ramp", 10, 6)
	holder.add_child(flag_no_ramp["root"])
	holder.add_child(flag_ramp["root"])
	var c_nr: PlayForgeCloth3D = flag_no_ramp["cloth"]
	var c_r: PlayForgeCloth3D = flag_ramp["cloth"]
	c_nr.managed_externally = true
	c_r.managed_externally = true
	c_nr.cloth_asset.solver_profile.use_transfer_motion_ramp = false
	c_nr.cloth_asset.solver_profile.world_inertia = 1.0
	c_nr.cloth_asset.solver_profile.max_move_speed = 100.0
	c_r.cloth_asset.solver_profile.use_transfer_motion_ramp = true
	c_r.cloth_asset.solver_profile.min_trans_speed = 1.0
	c_r.cloth_asset.solver_profile.max_trans_speed = 8.0
	c_r.cloth_asset.solver_profile.min_trans_blend = 0.0
	c_r.cloth_asset.solver_profile.max_trans_blend = 0.90
	c_nr.rebuild()
	c_r.rebuild()

	for i in range(25):
		var z := float(i) * 0.14
		(flag_no_ramp["root"] as Node3D).position.z = z
		(flag_ramp["root"] as Node3D).position.z = z
		var dt_step: float = 0.25 if i == 15 else DT
		c_nr.step_simulation(dt_step, false)
		c_r.step_simulation(dt_step, false)

	var v_nr := c_nr.get_render_vertices(1)
	var v_r := c_r.get_render_vertices(1)
	var finite_ok := true
	var max_lag_nr := 0.0
	var max_lag_r := 0.0
	for i in range(v_r.size()):
		if not v_r[i].is_finite():
			finite_ok = false
		max_lag_nr = maxf(max_lag_nr, absf(v_nr[i].z))
		max_lag_r = maxf(max_lag_r, absf(v_r[i].z))

	# 7B: Horizontal cloth draped under gravity onto a moving sphere (friction=0.90 drags cloth in +X vs friction=0.0).
	var drp_slip := _build_horizontal_draped_sheet(0.0)
	var drp_grip := _build_horizontal_draped_sheet(0.90)
	holder.add_child(drp_slip["mi"])
	holder.add_child(drp_grip["mi"])
	var cs0: PlayForgeCloth3D = drp_slip["cloth"]
	var cs1: PlayForgeCloth3D = drp_grip["cloth"]
	cs0.rebuild()
	cs1.rebuild()

	# Let cloth settle onto the sphere for 20 frames, then slide the sphere +0.35 m along +X.
	for _s in range(20):
		cs0.step_simulation(DT, false)
		cs1.step_simulation(DT, false)
	for i in range(35):
		var x := lerpf(0.0, 0.35, float(i) / 34.0)
		(drp_slip["collider"] as Node3D).position.x = x
		(drp_grip["collider"] as Node3D).position.x = x
		cs0.step_simulation(DT, false)
		cs1.step_simulation(DT, false)

	var vs0 := cs0.get_render_vertices(0)
	var vs1 := cs1.get_render_vertices(0)
	var mean_x0 := 0.0
	var mean_x1 := 0.0
	for i in range(vs0.size()):
		mean_x0 += vs0[i].x
		mean_x1 += vs1[i].x
	mean_x0 /= float(vs0.size())
	mean_x1 /= float(vs1.size())

	var ok := finite_ok and (max_lag_r < max_lag_nr * 0.75) and (mean_x1 > mean_x0 + 0.08)
	_check(
		"transfer_motion_ramp_fixup_dt_and_friction",
		ok,
		"finite=%s ramp_lag=%.4f m vs no_ramp=%.4f m | friction_drag_x=%.4f m vs slip_x=%.4f m" % [
			str(finite_ok), max_lag_r, max_lag_nr, mean_x1, mean_x0
		]
	)
	holder.queue_free()


func _test_8_skeletal_multi_section_gpu_rigid_and_skin_bindpose() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_skeletal_multi_section_character("T8_SkelSkirt")
	holder.add_child(st["root"])
	var mi: MeshInstance3D = st["mi"]
	var orig_mesh: Mesh = mi.mesh
	var orig_skin: Skin = mi.skin
	var sk: Skeleton3D = st["skeleton"]
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	cloth.rebuild()

	# Kick thighs forward to exercise bone-attached tapered capsules + LBS skinning!
	for i in range(35):
		var ang := sin(float(i) * 0.14) * 0.72
		sk.set_bone_pose_rotation(int(st["b_thigh_l"]), Quaternion(Vector3.RIGHT, ang))
		sk.set_bone_pose_rotation(int(st["b_thigh_r"]), Quaternion(Vector3.RIGHT, -ang))
		cloth.step_simulation(DT, true)

	var diag := cloth.get_diagnostics(1)
	var max_pen := float(diag.get("max_collider_penetration", 99.0))
	var rigid_surf_on_source := mi.mesh.get_surface_count()
	var source_keeps_gpu_skin := (mi.skin == orig_skin)

	cloth.sim_state = PlayForgeCloth3D.SimState.BYPASS
	cloth.step_simulation(DT, true)
	var bypass_restored := (mi.mesh == orig_mesh and mi.skin == orig_skin)

	var ok := cloth.is_skeletal_mesh() and (rigid_surf_on_source == 1) and source_keeps_gpu_skin and (max_pen < 0.002) and bypass_restored
	_check(
		"skeletal_multi_section_gpu_rigid_and_skin_bindpose",
		ok,
		"is_skeletal=%s rigid_gpu_surfs=%d keeps_skin=%s max_pen=%.5f m bypass_ok=%s" % [
			str(cloth.is_skeletal_mesh()), rigid_surf_on_source, str(source_keeps_gpu_skin), max_pen, str(bypass_restored)
		]
	)
	holder.queue_free()


func _test_9_skeletal_sim_to_display_and_snapshot_determinism() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var st := UnifiedClothBuilder.build_skeletal_sim_to_display_cape("T9_SkelCape")
	holder.add_child(st["root"])
	var sk: Skeleton3D = st["skeleton"]
	var cloth: PlayForgeCloth3D = st["cloth"]
	cloth.managed_externally = true
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(0.3, 0.0, -1.0).normalized(), 7.5, 0.25, 1.5, 0.0)
	cloth.set_shared_world(world)

	for i in range(25):
		sk.set_bone_pose_rotation(int(st["b_spine"]), Quaternion(Vector3.UP, sin(float(i) * 0.12) * 0.5))
		cloth.step_simulation(DT, true)

	var snap := cloth.save_cloth_state(1)
	for i in range(25, 45):
		sk.set_bone_pose_rotation(int(st["b_spine"]), Quaternion(Vector3.UP, sin(float(i) * 0.12) * 0.5))
		cloth.step_simulation(DT, true)
	var run1 := cloth.get_render_vertices(2)

	var restored := cloth.restore_cloth_state(snap, 1)
	for i in range(25, 45):
		sk.set_bone_pose_rotation(int(st["b_spine"]), Quaternion(Vector3.UP, sin(float(i) * 0.12) * 0.5))
		cloth.step_simulation(DT, true)
	var run2 := cloth.get_render_vertices(2)

	var max_diff := 0.0
	for i in range(min(run1.size(), run2.size())):
		max_diff = maxf(max_diff, run1[i].distance_to(run2[i]))
	var diag := cloth.get_diagnostics(1)

	var ok := restored and (int(diag.get("deformed_surface_count", 0)) == 1) and (run1.size() > 500) and (max_diff < 1e-6)
	_check(
		"skeletal_sim_to_display_and_snapshot_determinism",
		ok,
		"deformed_verts=%d snapshot_diff=%.8f m" % [run1.size(), max_diff]
	)
	holder.queue_free()


func _test_10_mixed_static_skeletal_crowd_50_parallel() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(1.0, 0.0, 0.3).normalized(), 6.0, 0.25, 1.5, 0.3)

	var ids := PackedInt32Array()
	var skels: Array = []
	var roots: Array = []

	for i in range(50):
		var col_i := i % 10
		var row_i := i / 10
		var pos := Vector3(float(col_i) * 2.0, 0.0, -float(row_i) * 14.0) # rows 3..4 > 35m culled!
		if i % 2 == 0:
			var st := UnifiedClothBuilder.build_static_vertex_color_flag("CrowdFlag_%d" % i, 12, 8)
			(st["root"] as Node3D).position = pos
			holder.add_child(st["root"])
			var c: PlayForgeCloth3D = st["cloth"]
			c.managed_externally = true
			c.set_shared_world(world)
			ids.append(c.get_sim_instance_id(1))
			skels.append(null)
			roots.append((st["mi"] as Node3D).global_transform)
		else:
			var st := UnifiedClothBuilder.build_skeletal_multi_section_character("CrowdSkel_%d" % i)
			(st["root"] as Node3D).position = pos
			holder.add_child(st["root"])
			var c: PlayForgeCloth3D = st["cloth"]
			c.managed_externally = true
			c.set_shared_world(world)
			ids.append(c.get_sim_instance_id(1))
			skels.append(st["skeleton"])
			roots.append((st["skeleton"] as Node3D).global_transform)

	# Measure 1T vs 8T vs 8T+Cull on mixed 25 Static + 25 Skeletal crowd in ONE parallel call!
	world.call("configure_worker_pool", 1)
	var t1_sum := 0.0
	for _f in range(15):
		var st1: Dictionary = world.call("step_mesh_batch_parallel", DT, ids, skels, roots, false, Vector3.ZERO, Vector3.FORWARD, 0.0, false)
		t1_sum += float(st1.get("worker_ms", 0.0))
	var t1_avg := t1_sum / 15.0

	world.call("configure_worker_pool", 8)
	var t8_sum := 0.0
	for _f in range(15):
		var st8: Dictionary = world.call("step_mesh_batch_parallel", DT, ids, skels, roots, false, Vector3.ZERO, Vector3.FORWARD, 0.0, false)
		t8_sum += float(st8.get("worker_ms", 0.0))
	var t8_avg := t8_sum / 15.0

	var st_cull: Dictionary = world.call("step_mesh_batch_parallel", DT, ids, skels, roots, true, Vector3(10.0, 1.5, 2.0), Vector3.FORWARD, 0.0, false)
	var culled := int(st_cull.get("culled_count", 0))
	var speedup := t1_avg / maxf(0.001, t8_avg)

	var ok := (ids.size() == 50) and (speedup > 2.2) and (culled > 0)
	_check(
		"mixed_static_skeletal_crowd_50_parallel",
		ok,
		"mixed=25Static+25Skel 1T=%.3f ms -> 8T=%.3f ms (%.2fx) culled=%d/50" % [t1_avg, t8_avg, speedup, culled]
	)
	holder.queue_free()
