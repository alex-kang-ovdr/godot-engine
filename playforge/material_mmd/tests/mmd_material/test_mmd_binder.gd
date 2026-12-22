extends SceneTree

const Binder := preload("res://addons/playforge_material_mmd/runtime/mmd_material_binder.gd")
const MeshBaker := preload("res://addons/playforge_material_mmd/runtime/mmd_cartoon_mesh_baker.gd")
const InverseLut := preload("res://addons/playforge_material_mmd/runtime/mmd_inverse_lut.gd")


func _fail(msg: String) -> void:
	push_error("FAIL: " + msg)
	quit(1)


func _make_test_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3(0, 0, 1))
	st.set_uv(Vector2(0, 0))
	st.add_vertex(Vector3(-0.5, 0.0, 0.0))
	st.set_normal(Vector3(0, 0, 1))
	st.set_uv(Vector2(1, 0))
	st.add_vertex(Vector3(0.5, 0.0, 0.0))
	st.set_normal(Vector3(0, 0, 1))
	st.set_uv(Vector2(0.5, 1))
	st.add_vertex(Vector3(0.0, 1.0, 0.0))

	var m_face := StandardMaterial3D.new()
	m_face.resource_name = "Mat_Face"
	m_face.albedo_color = Color(0.95, 0.85, 0.80, 1.0)
	st.set_material(m_face)
	st.commit(mesh)
	mesh.surface_set_name(0, "Mat_Face")

	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	st2.set_normal(Vector3(0, 0, 1))
	st2.set_uv(Vector2(0, 0))
	st2.add_vertex(Vector3(-0.2, 0.4, 0.01))
	st2.set_normal(Vector3(0, 0, 1))
	st2.set_uv(Vector2(1, 0))
	st2.add_vertex(Vector3(0.2, 0.4, 0.01))
	st2.set_normal(Vector3(0, 0, 1))
	st2.set_uv(Vector2(0.5, 0.6))
	st2.add_vertex(Vector3(0.0, 0.6, 0.01))
	var m_lash := StandardMaterial3D.new()
	m_lash.resource_name = "Mat_Eyelash"
	m_lash.albedo_color = Color(0.1, 0.1, 0.1, 0.8)
	st2.set_material(m_lash)
	st2.commit(mesh)
	mesh.surface_set_name(1, "Mat_Eyelash")

	var st3 := SurfaceTool.new()
	st3.begin(Mesh.PRIMITIVE_TRIANGLES)
	st3.set_normal(Vector3(0, 0, 1))
	st3.set_uv(Vector2(0, 0))
	st3.add_vertex(Vector3(-0.15, 0.42, 0.015))
	st3.set_normal(Vector3(0, 0, 1))
	st3.set_uv(Vector2(1, 0))
	st3.add_vertex(Vector3(0.15, 0.42, 0.015))
	st3.set_normal(Vector3(0, 0, 1))
	st3.set_uv(Vector2(0.5, 0.58))
	st3.add_vertex(Vector3(0.0, 0.58, 0.015))
	var m_blush := StandardMaterial3D.new()
	m_blush.resource_name = "Mat_Blush"
	m_blush.albedo_color = Color(1.0, 0.6, 0.6, 0.5)
	st3.set_material(m_blush)
	st3.commit(mesh)
	mesh.surface_set_name(2, "Mat_Blush")

	var st4 := SurfaceTool.new()
	st4.begin(Mesh.PRIMITIVE_TRIANGLES)
	st4.set_normal(Vector3(0, 0, 1))
	st4.set_uv(Vector2(0, 0))
	st4.add_vertex(Vector3(-0.1, 0.45, 0.02))
	st4.set_normal(Vector3(0, 0, 1))
	st4.set_uv(Vector2(1, 0))
	st4.add_vertex(Vector3(0.1, 0.45, 0.02))
	st4.set_normal(Vector3(0, 0, 1))
	st4.set_uv(Vector2(0.5, 0.55))
	st4.add_vertex(Vector3(0.0, 0.55, 0.02))
	var m_cut := StandardMaterial3D.new()
	m_cut.resource_name = "Mat_Cutout"
	m_cut.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	st4.set_material(m_cut)
	st4.commit(mesh)
	mesh.surface_set_name(3, "Mat_Cutout")
	return mesh


func _init() -> void:
	# Verify all 8 shaders load cleanly
	var shader_paths := [
		"res://addons/playforge_material_mmd/shaders/mmd_toon.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_toon_cull_back.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_toon_alpha.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_outline.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_anime_4tone.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_vrm_mtoon.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_toon_regions.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_toon_composite.gdshader",
	]
	for sp in shader_paths:
		var sh := load(sp)
		if sh == null or not (sh is Shader):
			_fail("Shader failed to load: " + sp)

	var root := Node3D.new()
	get_root().add_child(root)
	var mesh := _make_test_mesh()
	var inst_a := MeshInstance3D.new()
	inst_a.mesh = mesh
	var inst_b := MeshInstance3D.new()
	inst_b.mesh = mesh
	root.add_child(inst_a)
	root.add_child(inst_b)

	var binder := Binder.new()
	binder.target = NodePath("..")
	inst_a.add_child(binder)

	var manifest := {
		"lighting": {
			"key_energy": 3.0,
			"key_color": [1.0, 0.98, 0.95],
			"key_dir_godot": [0.4176, 0.6157, 0.6683],
			"fill_energy": 0.65,
			"fill_color": [0.82, 0.88, 1.0],
			"fill_dir_godot": [-0.5198, 0.4226, -0.7424],
			"world_ambient_linear": [0.104, 0.1235, 0.156],
		},
		"shader_defaults": {
			"ramp_lo": 0.44,
			"ramp_hi": 0.49,
			"shadow_tint_skin": [0.91, 0.78, 0.75],
			"shadow_tint_other": [0.74, 0.71, 0.82],
			"outline_width_m": 0.0018,
			"outline_color": [0.09, 0.06, 0.08],
		},
		"materials": [
			{"name": "Mat_Face", "orig_name": "颜", "is_skin": false, "use_alpha": false, "double_sided": false, "has_outline": true, "outline_width_m": 0.0018},
			{"name": "Mat_Eyelash", "is_skin": false, "use_alpha": true, "alpha_mode": "blend", "has_outline": false, "diffuse_alpha": 0.9},
			{"name": "Mat_Blush", "is_skin": false, "use_alpha": true, "alpha_mode": "blend", "has_outline": false, "diffuse_alpha": 0.6},
			{"name": "Mat_Cutout", "is_skin": false, "use_alpha": true, "alpha_mode": "scissor", "alpha_scissor": 0.5, "double_sided": false, "has_outline": false},
		],
	}

	var count := binder.apply(manifest)
	if count != 4:
		_fail("Expected 4 bound surfaces, got %d (%s)" % [count, binder.last_error])

	var face_mat := inst_a.get_surface_override_material(0) as ShaderMaterial
	var lash_mat := inst_a.get_surface_override_material(1) as ShaderMaterial
	var blush_mat := inst_a.get_surface_override_material(2) as ShaderMaterial
	var cut_mat := inst_a.get_surface_override_material(3) as ShaderMaterial
	if face_mat == null or face_mat.next_pass == null:
		_fail("Expected face ShaderMaterial with outline next_pass")
	if face_mat.shader.resource_path != "res://addons/playforge_material_mmd/shaders/mmd_toon_cull_back.gdshader":
		_fail("Expected double_sided=false to bind mmd_toon_cull_back.gdshader, got " + face_mat.shader.resource_path)
	if lash_mat == null or lash_mat.next_pass != null:
		_fail("Expected eyelash ShaderMaterial without outline next_pass")
	if blush_mat == null or lash_mat.render_priority >= blush_mat.render_priority:
		_fail("Expected monotonic render_priority for soft-alpha surfaces (%d vs %d)" % [lash_mat.render_priority, blush_mat.render_priority])
	if cut_mat == null or cut_mat.shader.resource_path != "res://addons/playforge_material_mmd/shaders/mmd_toon_cull_back.gdshader":
		_fail("Expected scissor double_sided=false to bind mmd_toon_cull_back.gdshader, got " + (cut_mat.shader.resource_path if cut_mat else "null"))
	if not bool(cut_mat.get_shader_parameter("use_alpha_scissor")):
		_fail("Expected use_alpha_scissor=true on cutout material")
	if inst_b.get_surface_override_material(0) != null:
		_fail("Shared mesh sibling was unexpectedly mutated")
	if inst_a.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED:
		_fail("Expected cutout/double-sided mesh to enable DOUBLE_SIDED shadow casting")
	if inst_b.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
		_fail("Shared mesh sibling cast_shadow was unexpectedly mutated")

	binder.view = Binder.View.LIGHTING
	if int(face_mat.get_shader_parameter("debug_view_mode")) != 2:
		_fail("debug_view_mode did not propagate to base shader")
	if int((face_mat.next_pass as ShaderMaterial).get_shader_parameter("debug_view_mode")) != 2:
		_fail("debug_view_mode did not propagate to outline next_pass")

	binder.view = Binder.View.DETAIL
	if int((face_mat.next_pass as ShaderMaterial).get_shader_parameter("debug_view_mode")) != 3:
		_fail("DETAIL debug_view_mode did not propagate to outline next_pass")

	# Key / Sky weight propagation
	binder.key_enabled = false
	binder.sky_enabled = true
	if absf(float(face_mat.get_shader_parameter("key_enabled_weight")) - 0.0) > 0.001:
		_fail("key_enabled_weight did not become 0.0")
	if absf(float(face_mat.get_shader_parameter("sky_enabled_weight")) - 1.0) > 0.001:
		_fail("sky_enabled_weight did not remain 1.0")
	binder.key_enabled = true
	binder.sky_enabled = false
	if absf(float(lash_mat.get_shader_parameter("key_enabled_weight")) - 1.0) > 0.001:
		_fail("alpha key_enabled_weight did not become 1.0")
	if absf(float(lash_mat.get_shader_parameter("sky_enabled_weight")) - 0.0) > 0.001:
		_fail("alpha sky_enabled_weight did not become 0.0")

	# Face toon runtime switching checks
	if not bool(face_mat.get_shader_parameter("is_face_surface")):
		_fail("Expected Mat_Face (颜) to be auto-detected as is_face_surface=true")
	if bool(cut_mat.get_shader_parameter("is_face_surface")):
		_fail("Expected non-face Mat_Cutout to remain is_face_surface=false")
	var radii: Vector3 = face_mat.get_shader_parameter("face_ellipsoid_radii")
	if radii.x <= 0.0 or radii.y <= 0.0:
		_fail("Expected auto-computed non-zero face_ellipsoid_radii, got " + str(radii))
	if int(face_mat.get_shader_parameter("face_normal_mode")) != 0 or bool(face_mat.get_shader_parameter("face_smoothstep_enabled")):
		_fail("Expected OFF_PARITY defaults to keep face toon disabled")
	if bool((face_mat.next_pass as ShaderMaterial).get_shader_parameter("face_mouth_outline_suppress")):
		_fail("Expected OFF_PARITY outline mask disabled")

	binder.face_toon_preset = Binder.FaceToonPreset.ANIME_SOFT_ELLIPSOID
	if int(face_mat.get_shader_parameter("face_normal_mode")) != 1:
		_fail("Expected ANIME_SOFT_ELLIPSOID face_normal_mode=1")
	if float(face_mat.get_shader_parameter("face_normal_blend")) <= 0.5:
		_fail("Expected ANIME_SOFT_ELLIPSOID face_normal_blend > 0.5")
	if float(face_mat.get_shader_parameter("face_light_pitch_flatten")) <= 0.4:
		_fail("Expected ANIME_SOFT_ELLIPSOID face_light_pitch_flatten > 0.4")
	if not bool(face_mat.get_shader_parameter("face_smoothstep_enabled")):
		_fail("Expected ANIME_SOFT_ELLIPSOID face_smoothstep_enabled=true")
	if float(face_mat.get_shader_parameter("face_mouth_lift")) <= 0.0 or float(face_mat.get_shader_parameter("face_sss_strength")) <= 0.0:
		_fail("Expected ANIME_SOFT_ELLIPSOID mouth lift and SSS strength > 0")
	if not bool((face_mat.next_pass as ShaderMaterial).get_shader_parameter("face_mouth_outline_suppress")):
		_fail("Expected ANIME_SOFT_ELLIPSOID outline mask enabled")
	var fixed_st: Vector3 = face_mat.get_shader_parameter("shadow_tint")
	if fixed_st.distance_to(Vector3(0.91, 0.78, 0.75)) > 0.01:
		_fail("Expected face_skin_tint_fix to apply skin shadow tint to 颜, got " + str(fixed_st))

	binder.face_skin_tint_fix = false
	var restored_st: Vector3 = face_mat.get_shader_parameter("shadow_tint")
	if restored_st.distance_to(Vector3(0.74, 0.71, 0.82)) > 0.01:
		_fail("Expected disabling face_skin_tint_fix to restore original tint, got " + str(restored_st))

	binder.face_toon_preset = Binder.FaceToonPreset.OFF_PARITY
	if int(face_mat.get_shader_parameter("face_normal_mode")) != 0 or bool(face_mat.get_shader_parameter("face_smoothstep_enabled")) or float(face_mat.get_shader_parameter("face_sss_strength")) != 0.0:
		_fail("Expected OFF_PARITY reset to clear all face toon params")
	if bool((face_mat.next_pass as ShaderMaterial).get_shader_parameter("face_mouth_outline_suppress")):
		_fail("Expected OFF_PARITY reset to disable outline mask")

	# Cartoon Guide: baked mesh, inverse LUT round-trips, feature uniforms & shadow-free proxy toggle
	if inst_a.mesh == mesh:
		_fail("Expected inst_a.mesh to be swapped to non-mutating baked ArrayMesh")
	if inst_b.mesh != mesh:
		_fail("Shared mesh sibling mesh reference was unexpectedly mutated")
	var baked_arr := inst_a.mesh.surface_get_arrays(0)
	if baked_arr.size() <= Mesh.ARRAY_TEX_UV2 or not (baked_arr[Mesh.ARRAY_COLOR] is PackedColorArray) or not (baked_arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array):
		_fail("Expected baked_mesh to contain ARRAY_COLOR and ARRAY_TEX_UV2")

	var lut_samples := [
		Vector3(0.25, 0.30, 0.40),
		Vector3(0.75, 0.60, 0.52),
		Vector3(0.18, 0.72, 0.80),
		Vector3(0.84, 0.82, 0.78),
	]
	for s in lut_samples:
		var aces_rt := InverseLut.inverse_aces_display(InverseLut.aces_display(s))
		var aces_err := maxf(absf(aces_rt.x - s.x), maxf(absf(aces_rt.y - s.y), absf(aces_rt.z - s.z)))
		if aces_err > 0.015:
			_fail("ACES inverse round-trip error too high: %f for %s -> %s" % [aces_err, str(s), str(aces_rt)])
		var agx_rt := InverseLut.inverse_agx_display(InverseLut.agx_display(s, 1.25, 1.0), 1.25, 1.0)
		var agx_err := maxf(absf(agx_rt.x - s.x), maxf(absf(agx_rt.y - s.y), absf(agx_rt.z - s.z)))
		if agx_err > 0.015:
			_fail("AgX inverse round-trip error too high: %f for %s -> %s" % [agx_err, str(s), str(agx_rt)])

	if InverseLut.get_aces_lut() == null or InverseLut.get_agx_lut(1.25, 1.0) == null:
		_fail("Expected cached 33^3 ImageTexture3D LUTs to be non-null")

	binder.apply_cartoon_guide_params({
		"outline_proxy_mode": true,
		"outline_screen_space": true,
		"outline_width_px": 2.6,
		"outline_face_scale": 0.8,
		"face_weight_enabled": true,
		"face_weight_falloff": 1.2,
		"uv_check_enabled": true,
		"uv_check_scale": 32.0,
		"df_ink_enabled": true,
		"ao_enabled": true,
		"ao_pre_ramp": true,
		"cel_tones": 3,
		"halftone_mode": 1,
		"hair_gloss_enabled": true,
		"fx_glow_enabled": true,
		"highlight_guard": true,
		"diag_mode": 3,
	})
	if float((face_mat.next_pass as ShaderMaterial).get_shader_parameter("outline_width_m")) != 0.0:
		_fail("Expected outline_proxy_mode to zero next_pass outline_width_m")
	var found_proxy: MeshInstance3D = null
	for ch in root.get_children():
		if ch is MeshInstance3D and ch.name.ends_with("_OutlineProxy"):
			found_proxy = ch
			break
	if found_proxy == null or not found_proxy.visible:
		_fail("Expected visible shadow-free _OutlineProxy when outline_proxy_mode=true")
	if found_proxy.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
		_fail("Expected _OutlineProxy cast_shadow == SHADOW_CASTING_SETTING_OFF")
	if int(face_mat.get_shader_parameter("cel_tones")) != 3 or int(face_mat.get_shader_parameter("halftone_mode")) != 1 or not bool(face_mat.get_shader_parameter("ao_enabled")):
		_fail("Expected Cartoon Guide uniforms to propagate onto face_mat")
	if int(lash_mat.get_shader_parameter("cel_tones")) != 3 or not bool(lash_mat.get_shader_parameter("uv_check_enabled")):
		_fail("Expected shared Cartoon Guide uniforms to propagate onto alpha mat")

	binder.apply_cartoon_guide_params({
		"outline_proxy_mode": false,
		"outline_screen_space": false,
		"uv_check_enabled": false,
		"df_ink_enabled": false,
		"ao_enabled": false,
		"cel_tones": 2,
		"halftone_mode": 0,
		"hair_gloss_enabled": false,
		"fx_glow_enabled": false,
		"highlight_guard": false,
		"diag_mode": 0,
	})
	if found_proxy.visible:
		_fail("Expected _OutlineProxy hidden when outline_proxy_mode=false")

	# Alternate shader styles compile & bind
	binder.style = Binder.ShaderStyle.FORTLAB_4TONE
	if binder.apply(manifest) != 4:
		_fail("FORTLAB_4TONE bind failed")
	binder.style = Binder.ShaderStyle.FORTLAB_MTOON
	if binder.apply(manifest) != 4:
		_fail("FORTLAB_MTOON bind failed")

	# Restore leaves no overrides, frees proxies, restores original mesh
	binder.restore()
	if inst_a.mesh != mesh:
		_fail("restore() did not restore original inst_a.mesh")
	for ch in root.get_children():
		if ch is MeshInstance3D and ch.name.ends_with("_OutlineProxy"):
			_fail("restore() did not remove _OutlineProxy node")
	if inst_a.get_surface_override_material(0) != null or inst_a.get_surface_override_material(1) != null or inst_a.get_surface_override_material(2) != null or inst_a.get_surface_override_material(3) != null:
		_fail("restore() did not clear overrides")
	if inst_a.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
		_fail("restore() did not roll back cast_shadow setting")

	# Original shared mesh materials intact
	if not (mesh.surface_get_material(0) is StandardMaterial3D):
		_fail("Base mesh material was mutated")

	print("MMD_BINDER_TEST_PASS shaders=8 bound=4 styles=4 baker=ok lut=ok proxy=ok cartoon_guide=ok rollback=ok")
	quit(0)
