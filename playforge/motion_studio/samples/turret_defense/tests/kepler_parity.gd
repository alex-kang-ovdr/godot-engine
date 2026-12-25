extends Node3D
## Renders heavy_turret / cannon / aa_turret in fixed poses (yaw + mid-salvo recoil) either with
## the verbatim Kepler shader (per-node uniforms, like ModuleVisual._pose) or with the
## MultiMesh shader (INSTANCE_CUSTOM + kepler_sim_time). tools/kepler_parity.py captures both
## with Movie Maker and requires the images to match.
##   Godot --path . res://tests/kepler_parity.tscn --write-movie out.png --fixed-fps 30 --quit-after 3 -- --variant=original|instanced [--assets=before|after]

const TurretField := preload("res://scripts/turret_field.gd")
const Demo := preload("res://scripts/turret_demo.gd")
const ORIGINAL := preload("res://shaders/kepler/module_vertex_mask.gdshader")

const T := 10.0
# kind index -> [yaw, salvo age at T]
const POSES := [[0.7, 0.20], [-1.2, 0.10], [2.0, 0.0]]

var variant := "instanced"
var assets := "before"


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv[0] == "variant": variant = kv[1]
		if kv[0] == "assets": assets = kv[1]
	var models: Array = Demo.load_models(assets, "kepler")
	var spacing := Demo._grid_spacing(models)
	_environment(spacing)
	var xforms: Array = []
	for k in models.size():
		xforms.append(Transform3D(Basis(), Vector3((k - 1) * spacing, 0, 0)))
	if variant == "original":
		for k in models.size():
			_original(models[k], xforms[k], POSES[k][0], POSES[k][1])
	else:
		var field: Node3D = TurretField.new()
		field.auto_process = false
		add_child(field)
		field.build(models, PackedInt32Array([0, 1, 2]), xforms)
		field.advance(T)
		for k in models.size():
			field.set_yaw_immediate(k, POSES[k][0])
			field.fire(k, T - POSES[k][1] if POSES[k][1] > 0.0 else TurretField.NO_FIRE)
		field.flush()


## Kepler ModuleVisual path: original shader, uniforms computed on the CPU.
func _original(model: Resource, xf: Transform3D, yaw: float, salvo_age: float) -> void:
	var mesh: ArrayMesh = model.mesh.duplicate()
	for s in mesh.get_surface_count():
		var src: ShaderMaterial = model.mesh.surface_get_material(s)
		var m := ShaderMaterial.new()
		m.shader = ORIGINAL
		for p in [&"base_color", &"base_texture", &"emission_color", &"metalness", &"surface_roughness"]:
			var v = src.get_shader_parameter(p)
			if v != null:
				m.set_shader_parameter(p, v)
		m.set_shader_parameter(&"yaw", yaw)
		m.set_shader_parameter(&"barrel_angles", model.barrel_angles())
		m.set_shader_parameter(&"barrel_origins", model.barrel_origins())
		m.set_shader_parameter(&"barrel_translations", Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO))
		var offsets := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
		var piece := Vector3.ZERO
		var strokes := Vector3.ZERO
		if salvo_age > 0.0:
			for k in model.barrel_count():
				strokes[k] = recoil_offset(model.recoil_distance, model.recoil_time, salvo_age - model.barrel_fire_delay()[k], model.recoil_kick)
		var axes: Basis = model.recoil_axes()
		var limit: Vector3 = model.recoil_max()
		if model.recoil_mode == 0:
			for k in 3:
				offsets[k] = axes[k] * minf(strokes[k], limit[k]) if strokes[k] > 0.0 else Vector3.ZERO
		elif model.recoil_mode == 1:
			var i := strokes.max_axis_index()
			piece = axes[i] * minf(strokes[i], limit[i]) if strokes[i] > 0.0 else Vector3.ZERO
		m.set_shader_parameter(&"recoil_offsets", offsets)
		m.set_shader_parameter(&"piece_recoil", piece)
		mesh.surface_set_material(s, m)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = xf
	mi.extra_cull_margin = 2.0
	add_child(mi)


## AtlasSprite.recoil_offset, verbatim.
static func recoil_offset(distance: float, duration: float, age: float, kick_seconds := 0.055) -> float:
	if age < 0 or duration <= 0 or age >= duration: return 0.0
	var kick_time := minf(kick_seconds, duration * 0.95)
	if age <= kick_time:
		return distance * (0.18 + 0.82 * (1.0 - pow(1.0 - age / kick_time, 2)))
	return distance * pow((duration - age) / (duration - kick_time), 2)


func _environment(spacing: float) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.08, 0.09, 0.11)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.58, 0.62)
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	# Fit the three modules (3 * spacing wide) in a 50 deg view from a 3/4 angle.
	var cam := Camera3D.new()
	cam.fov = 50.0
	var dist := 1.5 * spacing / tan(deg_to_rad(cam.fov * 0.5)) * 1.05
	cam.position = Vector3(0, dist * 0.55, dist * 0.85)
	add_child(cam)
	cam.look_at(Vector3(0, 0.8, 0))
