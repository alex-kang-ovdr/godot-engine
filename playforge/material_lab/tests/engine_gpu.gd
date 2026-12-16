extends SceneTree

const OUT := "res://results/engine_candidates.json"
const PROBES := "res://results/probes/"
const ShaderMat := preload("res://addons/playforge_material_lab/library.gd")
var specimen: MeshInstance3D
var overlay: ColorRect
var result: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_build_scene()
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	await _probe("MFC_EyeShader_MSM_Eye", _eye)
	await _probe("M_Hair_2021_HairLightingModel", _hair)
	await _probe("Character_SubsurfaceProfile", _skin)
	await _probe("SceneColor_Blur", _screen_blur)
	await _probe("Stencil_ID_Definitions", _stencil_mask)
	await _probe("Character_Rim_Suite", _rim)
	await _probe("DitherTemporalAA_Core", _dither)
	await _probe("MF_FPMeshCameraOffset", _camera_projection)
	await _probe("F_MED_TheHerald", _vertex_mask)
	var file := FileAccess.open(OUT, FileAccess.WRITE)
	file.store_string(JSON.stringify(result, "\t") + "\n")
	print("ENGINE_GPU_OK ", result.size())
	quit()


func _build_scene() -> void:
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.025, 0.035, 0.06)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.46, 0.55)
	env.ambient_light_energy = 0.6
	world.environment = env
	root.add_child(world)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 3.4)
	camera.current = true
	root.add_child(camera)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-30, -25, 0)
	light.light_energy = 1.6
	root.add_child(light)
	specimen = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.9
	sphere.height = 1.8
	sphere.radial_segments = 48
	sphere.rings = 32
	specimen.mesh = sphere
	root.add_child(specimen)
	var background := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(5, 3)
	background.mesh = plane
	background.position = Vector3(0, 0, -1.3)
	var bg := StandardMaterial3D.new()
	bg.albedo_color = Color(0.04, 0.14, 0.3)
	bg.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	background.material_override = bg
	root.add_child(background)
	overlay = ColorRect.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.visible = false
	root.add_child(overlay)


func _probe(id: String, configure: Callable) -> void:
	var first: Image
	var second: Image
	for pass_index in 2:
		overlay.visible = false
		configure.call(pass_index)
		await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if pass_index == 0:
			first = image
		else:
			second = image
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PROBES))
	first.save_png(ProjectSettings.globalize_path(PROBES + id + "_a.png"))
	second.save_png(ProjectSettings.globalize_path(PROBES + id + "_b.png"))
	var changed := 0
	var difference := 0.0
	for y in range(0, first.get_height(), 2):
		for x in range(0, first.get_width(), 2):
			var a := first.get_pixel(x, y)
			var b := second.get_pixel(x, y)
			var delta := absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
			if delta > 0.035:
				changed += 1
			difference += delta
	assert(changed >= 8 and difference > 1.0, "%s A/B frames too similar (pixels=%d delta=%.3f)" % [id, changed, difference])
	result[id] = {"status": "gpu_pass", "summary": "변경 표본 %d개 · RGB 차이 합계 %.3f · 원본과의 동등성은 별도 검토" % [changed, difference]}
	print("GPU_PROBE id=%s changed=%d delta=%.3f" % [id, changed, difference])


func _baseline() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.72, 0.39, 0.21)
	mat.roughness = 0.55
	return mat


func _eye(pass_index: int) -> void:
	if pass_index == 0:
		specimen.material_override = _baseline()
	else:
		specimen.material_override = ShaderMat.create("Eye_System")


func _hair(pass_index: int) -> void:
	if pass_index == 0:
		specimen.material_override = _baseline()
	else:
		specimen.material_override = ShaderMat.create("M_Character_Hair_MASTER")


func _skin(pass_index: int) -> void:
	var source_shader: Shader = load("res://shaders/ml_skin_sss.gdshader")
	var copy := ShaderMaterial.new()
	copy.shader = source_shader
	copy.set_shader_parameter("ml_mode", pass_index)
	specimen.material_override = copy


func _screen_blur(pass_index: int) -> void:
	overlay.visible = true
	var shader := Shader.new()
	shader.code = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_lod = 0.0;
void fragment() { COLOR = textureLod(screen_tex, SCREEN_UV, blur_lod); }
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("blur_lod", 0.0 if pass_index == 0 else 3.0)
	overlay.material = mat


func _stencil_mask(pass_index: int) -> void:
	var mat := Shader.new()
	mat.code = """
shader_type spatial;
render_mode unshaded, cull_back;
void fragment() { ALBEDO = vec3(UV.x < 0.5 ? 0.0 : 1.0, 0.15, UV.y); }
"""
	var sm := ShaderMaterial.new()
	sm.shader = mat
	if pass_index == 0:
		specimen.material_override = _baseline()
	else:
		specimen.material_override = sm


func _rim(pass_index: int) -> void:
	var mat: ShaderMaterial = ShaderMat.create("M_CharacterParent_2023")
	mat.set_shader_parameter("ml_rim_strength", 0.0 if pass_index == 0 else 2.5)
	specimen.material_override = mat


func _dither(pass_index: int) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/ml_derez_holo.gdshader")
	mat.set_shader_parameter("ml_wipe_height", -0.4 if pass_index == 0 else 0.55)
	specimen.material_override = mat


func _camera_projection(pass_index: int) -> void:
	var mat: ShaderMaterial = ShaderMat.create("VRM4U_MToon")
	mat.set_shader_parameter("ml_fov_z_flatten", 0.0 if pass_index == 0 else 0.4)
	specimen.material_override = mat


func _vertex_mask(pass_index: int) -> void:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded;
void fragment() { ALBEDO = COLOR.rgb; }
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	if pass_index == 0:
		specimen.material_override = mat
	else:
		var source_arrays: Array = specimen.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = source_arrays[Mesh.ARRAY_VERTEX]
		var colors := PackedColorArray()
		for vertex in verts:
			colors.append(Color(0.15, 0.8, 0.35) if vertex.y > 0.0 else Color(0.95, 0.3, 0.08))
		source_arrays[Mesh.ARRAY_COLOR] = colors
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, source_arrays)
		specimen.mesh = mesh
		specimen.material_override = mat
