extends Node3D

## PlayForge Material Lab PoC Lab
## 10 live Source character shader/material architecture stages for Godot 4.7.2 Mobile.

const SHADER_CHAR_PARENT := preload("res://addons/playforge_material_lab/shaders/ml_character_parent.gdshader")
const SHADER_ANIME := preload("res://addons/playforge_material_lab/shaders/ml_anime_shading.gdshader")
const SHADER_OUTLINE := preload("res://addons/playforge_material_lab/shaders/ml_anime_outline.gdshader")
const SHADER_MTOON := preload("res://addons/playforge_material_lab/shaders/ml_vrm_mtoon.gdshader")
const SHADER_EYE := preload("res://addons/playforge_material_lab/shaders/ml_eye_refraction.gdshader")
const SHADER_HAIR := preload("res://addons/playforge_material_lab/shaders/ml_hair_aniso.gdshader")
const SHADER_SKIN := preload("res://shaders/ml_skin_sss.gdshader")
const SHADER_DEREZ := preload("res://shaders/ml_derez_holo.gdshader")
const SHADER_SUPERLEVEL := preload("res://shaders/ml_superlevel_fx.gdshader")
const SHADER_CLOTH := preload("res://addons/playforge_material_lab/shaders/ml_cloth_wpo.gdshader")

const STAGES := [
	{
		"id": "poc_01_char_parent",
		"title": "01 · M_CharacterParent_2023",
		"sub": "S-Map/M-Map Multi-Layer PBR · Skin SSS · Rim · Emissive"
	},
	{
		"id": "poc_02_anime_shading",
		"title": "02 · M_MASTER_AnimeShading",
		"sub": "4-Tone / 2-Tone Cel Ramp · Anisotropic Band · TOD Normalization"
	},
	{
		"id": "poc_03_anime_outline",
		"title": "03 · M_AnimeOutline / Mobile",
		"sub": "Inverted-Hull Screen-Space Width · Distance Ink Fade"
	},
	{
		"id": "poc_04_vrm_mtoon",
		"title": "04 · VRM4U_MToon",
		"sub": "Shade Shift / Toony · View-Space MatCap · Rim · FOV Fix"
	},
	{
		"id": "poc_05_eye",
		"title": "05 · Eye_System",
		"sub": "Parallax Cornea Refraction · Iris Striations · Wet Clearcoat"
	},
	{
		"id": "poc_06_hair_aniso",
		"title": "06 · M_Hair_2021_HairLighting",
		"sub": "Dual-Lobe Kajiya-Kay Anisotropic Highlight · Strand Jitter"
	},
	{
		"id": "poc_07_skin_sss",
		"title": "07 · Character_SubsurfaceProfile",
		"sub": "Left: Pre-Integrated Skin SSS · Right: Standard Lambert/PBR"
	},
	{
		"id": "poc_08_derez_holo",
		"title": "08 · CharacterDeRezShader",
		"sub": "Holographic Voxel Dissolve · Glowing Wipe Edge · Scanline Rim"
	},
	{
		"id": "poc_09_superlevel_thinfilm",
		"title": "09 · Superlevel FX Suite",
		"sub": "Galaxy Screen-Space Parallax · Thin-Film Rainbow · Liquid Chrome"
	},
	{
		"id": "poc_10_cloth_wpo",
		"title": "10 · MF_ClothSimWPO_v2 + Fuzz",
		"sub": "Weight-Masked Vertex Wind · Rebuilt Normals · Cloth Fuzz Sheen"
	},
]

var _stage_roots: Array[Node3D] = []
var _animated_mats: Array[ShaderMaterial] = []
var _orbit_nodes: Array[Node3D] = []
var _active_idx: int = 0
var _elapsed: float = 0.0
var _manual_step: bool = false
var _auto_orbit: bool = true
var _compact_hud: bool = false

var _camera: Camera3D
var _key_light: DirectionalLight3D
var _rim_light: DirectionalLight3D
var _hud_layer: CanvasLayer
var _badge_title: Label
var _badge_sub: Label
var _hint_label: Label


func _ready() -> void:
	_setup_studio()
	_build_all_stages()
	_build_hud()
	var initial := _parse_cli_stage()
	set_stage(initial)


func _parse_cli_stage() -> int:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--stage="):
			return clampi(int(arg.split("=", false)[1]), 0, STAGES.size() - 1)
	return 0


func _process(delta: float) -> void:
	if not _manual_step:
		step_time(delta)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode >= KEY_0 and ke.keycode <= KEY_9:
			set_stage(ke.keycode - KEY_0)
		elif ke.keycode == KEY_RIGHT or ke.keycode == KEY_SPACE:
			set_stage((_active_idx + 1) % STAGES.size())
		elif ke.keycode == KEY_LEFT:
			set_stage((_active_idx - 1 + STAGES.size()) % STAGES.size())
		elif ke.keycode == KEY_R:
			_auto_orbit = not _auto_orbit
		elif ke.keycode == KEY_H:
			_hud_layer.visible = not _hud_layer.visible


func set_hud_mode(compact: bool) -> void:
	_compact_hud = compact
	if _hint_label != null:
		_hint_label.visible = not compact


func set_manual_step(enabled: bool) -> void:
	_manual_step = enabled


func set_stage(idx: int) -> void:
	_active_idx = clampi(idx, 0, STAGES.size() - 1)
	for i in range(_stage_roots.size()):
		_stage_roots[i].visible = (i == _active_idx)
	var meta: Dictionary = STAGES[_active_idx]
	if _badge_title != null:
		_badge_title.text = "GODOT 4.7.2 MOBILE PoC  ·  %s" % meta["title"]
		_badge_sub.text = meta["sub"]
	_apply_stage_camera(_active_idx)


func step_time(dt: float) -> void:
	_elapsed += dt
	for mat in _animated_mats:
		if mat != null:
			mat.set_shader_parameter("ml_time", _elapsed)
	if _auto_orbit and _active_idx < _orbit_nodes.size() and _orbit_nodes[_active_idx] != null:
		_orbit_nodes[_active_idx].rotation.y = sin(_elapsed * 0.75) * 0.24


func _apply_stage_camera(idx: int) -> void:
	if _camera == null:
		return
	match idx:
		4: # Eye macro closeup
			_camera.position = Vector3(0.0, 1.05, 2.55)
			_camera.look_at(Vector3(0.0, 1.02, 0.0), Vector3.UP)
			_camera.fov = 34.0
		6, 8: # Side-by-side comparisons
			_camera.position = Vector3(0.0, 1.25, 4.35)
			_camera.look_at(Vector3(0.0, 0.92, 0.0), Vector3.UP)
			_camera.fov = 38.0
		9: # Flowing cape
			_camera.position = Vector3(0.35, 1.22, 3.85)
			_camera.look_at(Vector3(0.0, 0.95, 0.0), Vector3.UP)
			_camera.fov = 40.0
		_:
			_camera.position = Vector3(0.0, 1.24, 3.55)
			_camera.look_at(Vector3(0.0, 0.96, 0.0), Vector3.UP)
			_camera.fov = 38.0


func _setup_studio() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.048, 0.078, 0.128)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.22, 0.28, 0.38)
	env.ambient_light_energy = 0.78
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.glow_intensity = 0.32
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.15
	we.environment = env
	add_child(we)

	_camera = Camera3D.new()
	_camera.current = true
	_camera.near = 0.05
	_camera.far = 80.0
	add_child(_camera)

	_key_light = DirectionalLight3D.new()
	_key_light.light_color = Color(1.0, 0.95, 0.89)
	_key_light.light_energy = 1.15
	_key_light.shadow_enabled = true
	_key_light.rotation_degrees = Vector3(-32.0, 48.0, 0.0)
	add_child(_key_light)

	_rim_light = DirectionalLight3D.new()
	_rim_light.light_color = Color(0.38, 0.78, 1.0)
	_rim_light.light_energy = 0.75
	_rim_light.rotation_degrees = Vector3(-18.0, -142.0, 0.0)
	add_child(_rim_light)

	var fill := OmniLight3D.new()
	fill.position = Vector3(-2.4, 1.6, 2.2)
	fill.light_color = Color(0.74, 0.84, 1.0)
	fill.light_energy = 0.42
	fill.omni_range = 10.0
	add_child(fill)

	# Studio floor disc + subtle matte surface
	var floor_mesh := CylinderMesh.new()
	floor_mesh.top_radius = 12.0
	floor_mesh.bottom_radius = 12.0
	floor_mesh.height = 0.06
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.055, 0.075, 0.115)
	floor_mat.roughness = 0.72
	floor_mat.metallic = 0.18
	var floor_mi := MeshInstance3D.new()
	floor_mi.mesh = floor_mesh
	floor_mi.material_override = floor_mat
	floor_mi.position = Vector3(0.0, -0.03, 0.0)
	add_child(floor_mi)


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	add_child(_hud_layer)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.035, 0.065, 0.115, 0.84)
	sb.border_color = Color(0.12, 0.62, 0.56, 0.72)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)
	panel.position = Vector2(18, 456)
	_hud_layer.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	panel.add_child(vbox)

	_badge_title = Label.new()
	_badge_title.add_theme_font_size_override("font_size", 15)
	_badge_title.add_theme_color_override("font_color", Color(0.92, 0.98, 0.99))
	vbox.add_child(_badge_title)

	_badge_sub = Label.new()
	_badge_sub.add_theme_font_size_override("font_size", 12)
	_badge_sub.add_theme_color_override("font_color", Color(0.56, 0.86, 0.82))
	vbox.add_child(_badge_sub)

	_hint_label = Label.new()
	_hint_label.text = "[0-9] / [← →] Stage   [R] Orbit   [H] HUD"
	_hint_label.add_theme_font_size_override("font_size", 12)
	_hint_label.add_theme_color_override("font_color", Color(0.75, 0.84, 0.92, 0.85))
	_hint_label.position = Vector2(650, 16)
	_hud_layer.add_child(_hint_label)


func _make_mat(shader: Shader, params: Dictionary = {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	for k in params.keys():
		m.set_shader_parameter(k, params[k])
	_animated_mats.append(m)
	return m


func _add_pedestal(parent: Node3D, pos: Vector3, radius: float = 0.62, accent: Color = Color(0.12, 0.65, 0.62)) -> void:
	var base := CylinderMesh.new()
	base.top_radius = radius
	base.bottom_radius = radius * 1.08
	base.height = 0.14
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.11, 0.14, 0.20)
	mat.roughness = 0.42
	mat.metallic = 0.5
	var mi := MeshInstance3D.new()
	mi.mesh = base
	mi.material_override = mat
	mi.position = pos + Vector3(0.0, 0.07, 0.0)
	parent.add_child(mi)

	var ring := TorusMesh.new()
	ring.inner_radius = radius * 0.94
	ring.outer_radius = radius * 1.01
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = accent
	rmat.emission_enabled = true
	rmat.emission = accent
	rmat.emission_energy_multiplier = 0.85
	var rmi := MeshInstance3D.new()
	rmi.mesh = ring
	rmi.material_override = rmat
	rmi.position = pos + Vector3(0.0, 0.14, 0.0)
	parent.add_child(rmi)


func _build_bust(parent: Node3D, pos: Vector3, mat_body: Material, mat_armor: Material, mat_head: Material, outline_mat: Material = null) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	parent.add_child(root)

	var parts: Array = [
		# Torso
		{"mesh": CapsuleMesh.new(), "pos": Vector3(0, 0.62, 0), "scale": Vector3(1.18, 0.72, 0.72), "mat": mat_body, "r": 0.34, "h": 0.86},
		# Shoulder armor
		{"mesh": SphereMesh.new(), "pos": Vector3(-0.46, 0.82, 0), "scale": Vector3(0.68, 0.56, 0.68), "mat": mat_armor, "r": 0.32, "h": 0.64},
		{"mesh": SphereMesh.new(), "pos": Vector3(0.46, 0.82, 0), "scale": Vector3(0.68, 0.56, 0.68), "mat": mat_armor, "r": 0.32, "h": 0.64},
		# Collar / tactical plate
		{"mesh": TorusMesh.new(), "pos": Vector3(0, 0.94, 0.04), "scale": Vector3(0.95, 0.95, 0.95), "mat": mat_armor, "r": 0.24, "h": 0.0},
		# Neck
		{"mesh": CylinderMesh.new(), "pos": Vector3(0, 1.05, 0), "scale": Vector3(1, 1, 1), "mat": mat_head, "r": 0.11, "h": 0.24},
		# Head
		{"mesh": SphereMesh.new(), "pos": Vector3(0, 1.33, 0.02), "scale": Vector3(0.88, 1.04, 0.94), "mat": mat_head, "r": 0.26, "h": 0.52},
	]
	for p in parts:
		var m = p["mesh"]
		if m is SphereMesh:
			m.radius = p["r"]
			m.height = p["h"]
			m.radial_segments = 48
			m.rings = 28
		elif m is CapsuleMesh:
			m.radius = p["r"]
			m.height = p["h"]
			m.radial_segments = 40
			m.rings = 16
		elif m is CylinderMesh:
			m.top_radius = p["r"]
			m.bottom_radius = p["r"] * 1.1
			m.height = p["h"]
			m.radial_segments = 32
		elif m is TorusMesh:
			m.inner_radius = 0.14
			m.outer_radius = 0.24
			m.rings = 32
			m.ring_segments = 20

		if outline_mat != null:
			m.surface_set_material(0, p["mat"])
			var mi := MeshInstance3D.new()
			mi.mesh = m
			mi.material_override = p["mat"]
			mi.position = p["pos"]
			mi.scale = p["scale"]
			root.add_child(mi)

			var mi_out := MeshInstance3D.new()
			mi_out.mesh = m
			mi_out.material_override = outline_mat
			mi_out.position = p["pos"]
			mi_out.scale = p["scale"]
			root.add_child(mi_out)
		else:
			var mi := MeshInstance3D.new()
			mi.mesh = m
			mi.material_override = p["mat"]
			mi.position = p["pos"]
			mi.scale = p["scale"]
			root.add_child(mi)
	return root


func _make_sphere(parent: Node3D, pos: Vector3, radius: float, mat: Material, outline_mat: Material = null) -> MeshInstance3D:
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 56
	sm.rings = 32
	var mi := MeshInstance3D.new()
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	if outline_mat != null:
		var mo := MeshInstance3D.new()
		mo.mesh = sm
		mo.material_override = outline_mat
		mo.position = pos
		parent.add_child(mo)
	return mi


func _build_all_stages() -> void:
	for i in range(STAGES.size()):
		var st := Node3D.new()
		st.name = STAGES[i]["id"]
		st.visible = false
		add_child(st)
		_stage_roots.append(st)
		var orbit := Node3D.new()
		st.add_child(orbit)
		_orbit_nodes.append(orbit)

		match i:
			0: _build_stage_0_char_parent(st, orbit)
			1: _build_stage_1_anime_shading(st, orbit)
			2: _build_stage_2_anime_outline(st, orbit)
			3: _build_stage_3_vrm_mtoon(st, orbit)
			4: _build_stage_4_eye(st, orbit)
			5: _build_stage_5_hair_aniso(st, orbit)
			6: _build_stage_6_skin_sss(st, orbit)
			7: _build_stage_7_derez_holo(st, orbit)
			8: _build_stage_8_superlevel(st, orbit)
			9: _build_stage_9_cloth_wpo(st, orbit)


func _build_stage_0_char_parent(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0, 0), 0.72, Color(0.14, 0.85, 0.96))
	var m_body := _make_mat(SHADER_CHAR_PARENT, {"ml_role": 0})
	var m_armor := _make_mat(SHADER_CHAR_PARENT, {"ml_role": 1})
	var m_skin := _make_mat(SHADER_CHAR_PARENT, {"ml_role": 2})
	_build_bust(orbit, Vector3(0, 0.14, 0), m_body, m_armor, m_skin)
	# Calibration spheres (Role 0, Role 1, Role 2)
	_make_sphere(orbit, Vector3(-1.12, 0.92, -0.1), 0.28, m_body)
	_make_sphere(orbit, Vector3(1.12, 0.92, -0.1), 0.28, m_armor)
	_make_sphere(orbit, Vector3(1.12, 1.56, -0.1), 0.22, m_skin)


func _build_stage_1_anime_shading(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0, 0), 0.72, Color(0.98, 0.62, 0.36))
	var m_out := _make_mat(SHADER_OUTLINE, {"ml_width_px": 2.8, "ml_ink_color": Color(0.10, 0.04, 0.12)})
	var m_4tone := _make_mat(SHADER_ANIME, {"ml_tones": 4, "ml_base_color": Color(0.96, 0.75, 0.62), "ml_shadow_1": Color(0.72, 0.44, 0.50), "ml_shadow_2": Color(0.38, 0.24, 0.44)})
	var m_jacket := _make_mat(SHADER_ANIME, {"ml_tones": 4, "ml_base_color": Color(0.22, 0.48, 0.88), "ml_shadow_1": Color(0.14, 0.28, 0.58), "ml_shadow_2": Color(0.08, 0.12, 0.32)})
	var m_2tone := _make_mat(SHADER_ANIME, {"ml_tones": 2, "ml_base_color": Color(0.95, 0.52, 0.35), "ml_shadow_2": Color(0.35, 0.14, 0.30)})
	_build_bust(orbit, Vector3(0, 0.14, 0), m_jacket, m_2tone, m_4tone, m_out)
	_make_sphere(orbit, Vector3(-1.08, 0.95, 0), 0.32, m_4tone, m_out)
	_make_sphere(orbit, Vector3(1.08, 0.95, 0), 0.32, m_2tone, m_out)


func _build_stage_2_anime_outline(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(-0.72, 0, 0.2), 0.56, Color(0.25, 0.90, 0.82))
	_add_pedestal(st, Vector3(0.88, 0, -0.9), 0.56, Color(0.42, 0.56, 0.86))
	var m_near_out := _make_mat(SHADER_OUTLINE, {"ml_width_px": 4.8, "ml_ink_color": Color(0.05, 0.02, 0.08)})
	var m_far_out := _make_mat(SHADER_OUTLINE, {"ml_width_px": 2.6, "ml_ink_color": Color(0.18, 0.26, 0.45), "ml_far_ink_color": Color(0.36, 0.48, 0.72), "ml_fade_start": 2.5, "ml_fade_end": 7.0})
	var m_cel := _make_mat(SHADER_ANIME, {"ml_tones": 3, "ml_base_color": Color(0.90, 0.88, 0.82), "ml_shadow_1": Color(0.55, 0.58, 0.72), "ml_shadow_2": Color(0.28, 0.30, 0.48)})
	_build_bust(orbit, Vector3(-0.72, 0.14, 0.2), m_cel, m_cel, m_cel, m_near_out)
	_build_bust(orbit, Vector3(0.88, 0.14, -0.9), m_cel, m_cel, m_cel, m_far_out)


func _build_stage_3_vrm_mtoon(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0, 0), 0.72, Color(0.45, 0.84, 1.0))
	var m_skin := _make_mat(SHADER_MTOON, {"ml_lit_color": Color(0.97, 0.82, 0.74), "ml_shade_color": Color(0.68, 0.48, 0.56), "ml_matcap_strength": 0.25})
	var m_coat := _make_mat(SHADER_MTOON, {"ml_lit_color": Color(0.26, 0.38, 0.68), "ml_shade_color": Color(0.12, 0.16, 0.34), "ml_matcap_strength": 0.85, "ml_rim_color": Color(0.42, 0.92, 1.0)})
	var m_hair := _make_mat(SHADER_MTOON, {"ml_lit_color": Color(0.88, 0.32, 0.44), "ml_shade_color": Color(0.42, 0.14, 0.32), "ml_matcap_strength": 0.95})
	_build_bust(orbit, Vector3(0, 0.14, 0), m_coat, m_hair, m_skin)
	_make_sphere(orbit, Vector3(-1.05, 0.98, 0.05), 0.31, m_coat)
	_make_sphere(orbit, Vector3(1.05, 0.98, 0.05), 0.31, m_hair)


func _build_stage_4_eye(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0.18, 0), 0.92, Color(0.18, 0.82, 1.0))
	var m_eye_blue := _make_mat(SHADER_EYE, {
		"ml_iris_outer": Color(0.06, 0.32, 0.68),
		"ml_iris_inner": Color(0.24, 0.86, 0.98),
		"ml_refraction_depth": 0.08
	})
	var m_eye_amber := _make_mat(SHADER_EYE, {
		"ml_iris_outer": Color(0.56, 0.22, 0.04),
		"ml_iris_inner": Color(0.98, 0.76, 0.22),
		"ml_refraction_depth": 0.08
	})
	var eye_l := _make_sphere(orbit, Vector3(-0.56, 1.02, 0.0), 0.46, m_eye_blue)
	eye_l.rotation_degrees = Vector3(4.0, 10.0, 0.0)
	var eye_r := _make_sphere(orbit, Vector3(0.56, 1.02, 0.0), 0.46, m_eye_amber)
	eye_r.rotation_degrees = Vector3(4.0, -10.0, 0.0)


func _build_stage_5_hair_aniso(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0, 0), 0.72, Color(0.96, 0.56, 0.34))
	var m_hair := _make_mat(SHADER_HAIR, {
		"ml_hair_base": Color(0.16, 0.09, 0.08),
		"ml_hair_tip": Color(0.46, 0.22, 0.16),
		"ml_spec_secondary": Color(0.95, 0.54, 0.26)
	})
	var m_hair_silver := _make_mat(SHADER_HAIR, {
		"ml_hair_base": Color(0.22, 0.26, 0.36),
		"ml_hair_tip": Color(0.58, 0.68, 0.86),
		"ml_spec_secondary": Color(0.48, 0.84, 1.0)
	})
	# Crown + sculpted hair ribbons
	_make_sphere(orbit, Vector3(0, 1.32, 0), 0.42, m_hair)
	for k in range(7):
		var angle := -1.1 + float(k) * 0.36
		var lock := CapsuleMesh.new()
		lock.radius = 0.11
		lock.height = 0.96
		lock.radial_segments = 32
		lock.rings = 16
		var mi := MeshInstance3D.new()
		mi.mesh = lock
		mi.material_override = m_hair if k % 2 == 0 else m_hair_silver
		mi.position = Vector3(sin(angle) * 0.42, 0.96 - abs(angle) * 0.08, cos(angle) * 0.22)
		mi.rotation.z = -angle * 0.28
		orbit.add_child(mi)
	_make_sphere(orbit, Vector3(-1.06, 0.95, 0.0), 0.32, m_hair)
	_make_sphere(orbit, Vector3(1.06, 0.95, 0.0), 0.32, m_hair_silver)


func _build_stage_6_skin_sss(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(-0.78, 0, 0), 0.58, Color(0.96, 0.38, 0.28))
	_add_pedestal(st, Vector3(0.78, 0, 0), 0.58, Color(0.42, 0.48, 0.56))
	var m_sss := _make_mat(SHADER_SKIN, {"ml_mode": 0, "ml_sss_width": 0.68})
	var m_pbr := _make_mat(SHADER_SKIN, {"ml_mode": 1})
	_build_bust(orbit, Vector3(-0.78, 0.14, 0), m_sss, m_sss, m_sss)
	_build_bust(orbit, Vector3(0.78, 0.14, 0), m_pbr, m_pbr, m_pbr)
	_make_sphere(orbit, Vector3(-1.42, 0.62, 0.25), 0.22, m_sss)
	_make_sphere(orbit, Vector3(1.42, 0.62, 0.25), 0.22, m_pbr)


func _build_stage_7_derez_holo(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0, 0), 0.72, Color(0.14, 0.92, 1.0))
	var m_derez := _make_mat(SHADER_DEREZ, {"ml_wipe_height": 0.16})
	_build_bust(orbit, Vector3(0, 0.14, 0), m_derez, m_derez, m_derez)
	# Floating holographic cube fragments
	var cube_m := BoxMesh.new()
	cube_m.size = Vector3(0.08, 0.08, 0.08)
	var cube_mat := StandardMaterial3D.new()
	cube_mat.albedo_color = Color(0.2, 0.92, 1.0)
	cube_mat.emission_enabled = true
	cube_mat.emission = Color(0.18, 0.92, 1.0)
	cube_mat.emission_energy_multiplier = 2.4
	for j in range(14):
		var a := float(j) * 0.45
		var ci := MeshInstance3D.new()
		ci.mesh = cube_m
		ci.material_override = cube_mat
		ci.position = Vector3(cos(a) * (0.42 + float(j % 3) * 0.14), 0.85 + float(j) * 0.07, sin(a) * 0.35)
		ci.rotation = Vector3(a, a * 0.7, 0.2)
		orbit.add_child(ci)


func _build_stage_8_superlevel(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(-1.12, 0, 0), 0.50, Color(0.56, 0.32, 0.98))
	_add_pedestal(st, Vector3(0.0, 0, 0), 0.50, Color(0.28, 0.92, 0.82))
	_add_pedestal(st, Vector3(1.12, 0, 0), 0.50, Color(0.76, 0.88, 0.98))

	var m_galaxy := _make_mat(SHADER_SUPERLEVEL, {"ml_fx_mode": 0})
	var m_prism := _make_mat(SHADER_SUPERLEVEL, {"ml_fx_mode": 1})
	var m_chrome := _make_mat(SHADER_SUPERLEVEL, {"ml_fx_mode": 2})

	_build_bust(orbit, Vector3(-1.12, 0.14, 0), m_galaxy, m_galaxy, m_galaxy)
	_build_bust(orbit, Vector3(0.0, 0.14, 0), m_prism, m_prism, m_prism)
	_build_bust(orbit, Vector3(1.12, 0.14, 0), m_chrome, m_chrome, m_chrome)


func _build_stage_9_cloth_wpo(st: Node3D, orbit: Node3D) -> void:
	_add_pedestal(st, Vector3(0, 0, 0), 0.78, Color(0.95, 0.36, 0.45))
	var m_cloth := _make_mat(SHADER_CLOTH, {"ml_wind_amp": 0.22, "ml_wind_freq": 3.4, "ml_fuzz_strength": 1.15})
	var m_gold := _make_mat(SHADER_CHAR_PARENT, {"ml_role": 1, "ml_accent_color": Color(0.92, 0.74, 0.28)})

	# Compact collar/clasp on the left, cape displayed cleanly in hero frame
	var clasp := TorusMesh.new()
	clasp.inner_radius = 0.12
	clasp.outer_radius = 0.20
	var clasp_mi := MeshInstance3D.new()
	clasp_mi.mesh = clasp
	clasp_mi.material_override = m_gold
	clasp_mi.position = Vector3(0.0, 1.66, 0.08)
	clasp_mi.rotation_degrees = Vector3(12.0, -24.0, 0.0)
	orbit.add_child(clasp_mi)

	# Subdivided Cape PlaneMesh pinned at top (UV.y=0)
	var cape := PlaneMesh.new()
	cape.size = Vector2(1.48, 1.48)
	cape.subdivide_width = 36
	cape.subdivide_depth = 48
	cape.orientation = PlaneMesh.FACE_Z
	var cape_mi := MeshInstance3D.new()
	cape_mi.mesh = cape
	cape_mi.material_override = m_cloth
	cape_mi.position = Vector3(0.0, 0.96, 0.0)
	cape_mi.rotation_degrees = Vector3(8.0, -26.0, 0.0)
	orbit.add_child(cape_mi)
