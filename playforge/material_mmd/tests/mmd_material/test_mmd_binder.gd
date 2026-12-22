extends SceneTree

const Binder := preload("res://addons/playforge_material_mmd/runtime/mmd_material_binder.gd")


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
	return mesh


func _init() -> void:
	# Verify all 6 shaders load cleanly
	var shader_paths := [
		"res://addons/playforge_material_mmd/shaders/mmd_toon.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_toon_cull_back.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_toon_alpha.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_outline.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_anime_4tone.gdshader",
		"res://addons/playforge_material_mmd/shaders/mmd_vrm_mtoon.gdshader",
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
			"outline_width_m": 0.0018,
			"outline_color": [0.09, 0.06, 0.08],
		},
		"materials": [
			{"name": "Mat_Face", "is_skin": true, "use_alpha": false, "double_sided": false, "has_outline": true, "outline_width_m": 0.0018},
			{"name": "Mat_Eyelash", "is_skin": false, "use_alpha": true, "has_outline": false, "diffuse_alpha": 0.9},
		],
	}

	var count := binder.apply(manifest)
	if count != 2:
		_fail("Expected 2 bound surfaces, got %d (%s)" % [count, binder.last_error])

	var face_mat := inst_a.get_surface_override_material(0) as ShaderMaterial
	var lash_mat := inst_a.get_surface_override_material(1) as ShaderMaterial
	if face_mat == null or face_mat.next_pass == null:
		_fail("Expected face ShaderMaterial with outline next_pass")
	if face_mat.shader.resource_path != "res://addons/playforge_material_mmd/shaders/mmd_toon_cull_back.gdshader":
		_fail("Expected double_sided=false to bind mmd_toon_cull_back.gdshader, got " + face_mat.shader.resource_path)
	if lash_mat == null or lash_mat.next_pass != null:
		_fail("Expected eyelash ShaderMaterial without outline next_pass")
	if inst_b.get_surface_override_material(0) != null:
		_fail("Shared mesh sibling was unexpectedly mutated")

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

	# Alternate shader styles compile & bind
	binder.style = Binder.ShaderStyle.FORTLAB_4TONE
	if binder.apply(manifest) != 2:
		_fail("FORTLAB_4TONE bind failed")
	binder.style = Binder.ShaderStyle.FORTLAB_MTOON
	if binder.apply(manifest) != 2:
		_fail("FORTLAB_MTOON bind failed")

	# Restore leaves no overrides
	binder.restore()
	if inst_a.get_surface_override_material(0) != null or inst_a.get_surface_override_material(1) != null:
		_fail("restore() did not clear overrides")

	# Original shared mesh materials intact
	if not (mesh.surface_get_material(0) is StandardMaterial3D):
		_fail("Base mesh material was mutated")

	print("MMD_BINDER_TEST_PASS shaders=6 bound=2 styles=4 cull_back=ok light_weights=ok rollback=ok")
	quit(0)
