extends SceneTree

## Headless contract test suite for PlayForgeYebis Zone A (G04 PassGraph, LUT Baker, Volume3D, ResourcePool).

var _failures: PackedStringArray = PackedStringArray()


func _initialize() -> void:
	call_deferred("_run_all")


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		printerr("FAIL: %s" % msg)


func _run_all() -> void:
	_test_pass_graph_valid()
	_test_pass_graph_cycle_and_hazard_rejection()
	_test_lut_baker_and_cube_import()
	_test_volume_3d_priority_and_blend()
	_test_resource_pool_camera_cut()
	_test_addon_paths()

	if _failures.is_empty():
		print("ALL_CONTRACTS_PASSED (6 suites)")
		quit(0)
	else:
		printerr("CONTRACTS_FAILED: %d failure(s)" % _failures.size())
		quit(1)


func _test_pass_graph_valid() -> void:
	var p := YebisProfile.create_preset_motion_showcase()
	p.dof.enabled = true
	var g_desk := YebisPassGraph.build_standard_graph(p, false)
	_assert(g_desk.compile(), "Desktop PassGraph should compile without errors")
	_assert(g_desk.get_last_schedule().size() == 6, "Expected 6 active desktop passes, got %d" % g_desk.get_last_schedule().size())

	var g_mob := YebisPassGraph.build_standard_graph(p, true)
	_assert(g_mob.compile(), "Mobile PassGraph should compile without errors")
	_assert(g_mob.get_last_schedule().has(&"yebis_final_composite"), "Mobile graph must include final composite")


func _test_pass_graph_cycle_and_hazard_rejection() -> void:
	var g := YebisPassGraph.new()
	g.add_pass(YebisPassDescriptor.new(&"pass_a", PackedStringArray(["missing_tex"]), PackedStringArray(["tex_a"])))
	_assert(not g.compile(), "Graph reading undeclared resource must fail compile()")

	var g2 := YebisPassGraph.new()
	g2.add_pass(YebisPassDescriptor.new(&"pass_rw", PackedStringArray(["scene_color"]), PackedStringArray(["scene_color"])))
	_assert(not g2.compile(), "Graph with same-pass read/write hazard must fail compile()")


func _test_lut_baker_and_cube_import() -> void:
	var tmp_cube := "user://test_warm.cube"
	var abs_cube := ProjectSettings.globalize_path(tmp_cube)
	var f := FileAccess.open(abs_cube, FileAccess.WRITE)
	_assert(f != null, "Should create temp .cube file")
	if f != null:
		f.store_line("TITLE \"WarmTest\"")
		f.store_line("LUT_3D_SIZE 2")
		# 2x2x2 cube boosting red slightly
		var entries := [
			"0.0 0.0 0.0", "1.0 0.0 0.0",
			"0.0 1.0 0.0", "1.0 1.0 0.0",
			"0.0 0.0 0.85", "1.0 0.0 0.85",
			"0.0 1.0 0.85", "1.0 1.0 0.85",
		]
		for e in entries:
			f.store_line(e)
		f.close()

	var baker := YebisColorLutBaker.new()
	var gs := YebisGradingSettings.new()
	gs.cube_lut_path = abs_cube
	gs.lut_strength = 1.0
	var rebaked := baker.ensure_baked(gs, true)
	_assert(rebaked, "First bake must return true")
	_assert(not baker.ensure_baked(gs, true), "Second identical bake must hit hash cache and return false")

	var strip := baker.get_strip_image()
	_assert(strip != null and strip.get_width() == 1024 and strip.get_height() == 32, "Strip LUT must be 1024x32")
	var tex3d := baker.get_texture_3d()
	_assert(tex3d != null and tex3d.get_depth() == 32, "3D LUT must be 32x32x32")
	var px := strip.get_pixel(31 * 32 + 31, 31)
	_assert(px.b < 0.92 and px.r > 0.95, "Cube LUT blue scale (0.85) should be baked into strip LUT")

	if FileAccess.file_exists(abs_cube):
		DirAccess.remove_absolute(abs_cube)


func _test_volume_3d_priority_and_blend() -> void:
	var base := YebisProfile.create_preset_vanilla()
	var v_global := YebisVolume3D.new()
	v_global.is_global = true
	v_global.priority = 0
	v_global.profile = YebisProfile.create_preset_cinematic()

	var v_local := YebisVolume3D.new()
	v_local.is_global = false
	v_local.priority = 10
	v_local.shape = YebisVolume3D.ShapeType.SPHERE
	v_local.sphere_radius = 4.0
	v_local.blend_distance = 2.0
	v_local.profile = YebisProfile.create_preset_glare_showcase()

	var out_inside := YebisVolume3D.evaluate_volumes([v_global, v_local], Vector3(0, 0, 0), base)
	_assert(out_inside.glare.anamorphic_intensity > 0.7, "Inside high-priority volume should take glare showcase intensity")

	var out_outside := YebisVolume3D.evaluate_volumes([v_global, v_local], Vector3(12, 0, 0), base)
	_assert(absf(out_outside.glare.anamorphic_intensity - v_global.profile.glare.anamorphic_intensity) < 0.01, "Outside local volume should fall back to global cinematic")
	v_global.free()
	v_local.free()


func _test_resource_pool_camera_cut() -> void:
	var pool := YebisResourcePool.new()
	var tf_a := Transform3D(Basis.IDENTITY, Vector3(0, 1, 0))
	var tf_b := Transform3D(Basis.IDENTITY, Vector3(0, 1, -0.05))
	var tf_jump := Transform3D(Basis.IDENTITY, Vector3(50, 1, 0))
	var proj := Projection.create_perspective(45.0, 1.77, 0.1, 100.0)

	var h1 := pool.evaluate_camera_history(tf_a, proj)
	_assert(bool(h1["camera_cut"]) == true, "First frame must trigger camera_cut")
	var h2 := pool.evaluate_camera_history(tf_b, proj)
	_assert(bool(h2["camera_cut"]) == false, "Small camera move must preserve history")
	var h3 := pool.evaluate_camera_history(tf_jump, proj)
	_assert(bool(h3["camera_cut"]) == true, "Teleport jump > 3.5m must trigger camera_cut")


func _test_addon_paths() -> void:
	_assert(YebisCompositorEffect.SHADER_DIR == "res://addons/playforge_material_yebis/shaders/", "SHADER_DIR must use playforge_material_yebis")
	_assert(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(YebisCompositorEffect.SHADER_DIR)), "SHADER_DIR must exist")
	var compat_sh := load("res://addons/playforge_material_yebis/fallback/yebis_compat_post.gdshader") as Shader
	_assert(compat_sh != null and not compat_sh.code.is_empty(), "Compat fallback shader must load")
	_assert(YebisResourcePool.CONTEXT == &"playforge_material_yebis", "ResourcePool CONTEXT must match addon folder")
