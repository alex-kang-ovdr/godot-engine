extends Node3D

const Subject := preload("../demo/subject.gd")
const Mascot := preload("mascot.gd")
const STEP := 1.0 / 60.0
const FIELDS := {"damping":"damping", "stiffness":"stiffness", "limitAngle":"limit_angle",
	"radius":"radius", "alpha":"alpha", "timeScale":"time_scale"}
var actor: Subject
var doll: Mascot
var camera := Camera3D.new()
var focus := Vector3.UP
var size := 2.36
var yaw := 0.23
var pitch := 0.12
var zoom := 1.0
var motion := 0
var chain := 0
var duration := 240
var playing := true
var speed := 1.0
var accum := 0.0
var seek_target := -1
var reports := 0.0
var initial: Dictionary
var bridge: JavaScriptObject
var callback: JavaScriptObject
var toggles := {"physics":true, "bones":false, "colliders":false, "constraints":false,
	"angles":false, "forces":false, "reference":false}

func _ready() -> void:
	_stage()
	_open(false)
	if OS.has_feature("web"):
		bridge = JavaScriptBridge.get_interface("window")
		callback = JavaScriptBridge.create_callback(_receive)
		bridge.kawaiiCommand = callback
		_report(true)

func _stage() -> void:
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("141b30")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("d9d9ff")
	environment.ambient_light_energy = 0.50
	camera.environment = environment
	for spec in [[-36, -36, 0.81, "fff1e8"], [-18, 135, 1.14, "96aeff"], [-30, 54, 0.34, "d9faff"]]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(spec[0], spec[1], 0)
		light.light_energy = spec[2]
		light.light_color = Color(spec[3])
		add_child(light)
	var plane := MeshInstance3D.new()
	var geo := PlaneMesh.new()
	geo.size = Vector2(80, 80)
	plane.mesh = geo
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
varying vec2 xz;
void vertex(){xz = VERTEX.xz;}
void fragment(){
	vec2 grid = xz * 2.0;
	vec2 lines = abs(fract(grid - 0.5) - 0.5) / max(fwidth(grid), vec2(0.00001));
	float d = length(xz);
	float fade = exp(-d*d * 0.084);
	float line = 1.0 - min(min(lines.x, lines.y), 1.0);
	float edge = max(fwidth(d), 0.001);
	float ring = 1.0 - smoothstep(0.002, 0.002 + edge, abs(d - 0.93));
	float halo = 1.0 - smoothstep(0.91, 0.93 + edge, d);
	vec3 base = vec3(0.07843,0.10588,0.18824);
	vec3 col = base + fade * (vec3(0.066,0.058,0.112) + line * vec3(0.089,0.082,0.144));
	col += vec3(0.045,0.026,0.084) * halo + vec3(0.23,0.18,0.39) * ring;
	col *= 1.0 - 0.57 * exp(-dot(xz*vec2(2.4,4.5), xz*vec2(2.4,4.5)));
	ALBEDO = col;
}"""
	var material := ShaderMaterial.new()
	material.shader = shader
	plane.material_override = material
	add_child(plane)

func _open(custom: bool, has_settings := false) -> void:
	var next := Subject.new()
	add_child(next)
	var model: Mascot
	if custom:
		var problem := next.load_character("/tmp/model.glb", "/tmp/profile.json" if has_settings else "")
		if problem != "":
			next.free()
			bridge.kawaiiError(problem)
			return
	else:
		next.build_example()
		model = Mascot.new()
		next.add_child(model)
		model.build(next.generated)
	if actor: actor.free()
	actor = next
	doll = model
	chain = 0
	motion = 0
	initial = actor.profile.document.duplicate(true)
	duration = 240
	focus = Vector3(0, 0.98, 0)
	size = 2.36
	if custom:
		if actor.clip != "":
			duration = maxi(2, roundi(actor.player.get_animation(actor.clip).length / STEP))
		var bounds := AABB()
		for mesh in actor.find_children("*", "MeshInstance3D", true, false):
			if not mesh.skin or not mesh.mesh: continue
			var box: AABB = mesh.global_transform * mesh.get_aabb()
			bounds = bounds.merge(box) if bounds.has_surface() else box
		if bounds.has_surface():
			focus = bounds.get_center()
			size = maxf(0.25, maxf(bounds.size.x, bounds.size.y) * 1.42)
	_reset_camera()
	_options()
	_seek(0)

func _reset_camera() -> void:
	yaw = 0.23
	pitch = 0.12
	zoom = 1.0
	_orbit()

func _orbit() -> void:
	camera.size = size / zoom
	camera.position = focus + Vector3(sin(yaw)*cos(pitch), sin(pitch), cos(yaw)*cos(pitch)) * maxf(5, size)
	camera.look_at(focus)

func _options() -> void:
	actor.enabled = toggles.physics
	actor.show_bones = toggles.bones
	actor.show_limits = toggles.colliders
	actor.show_constraints = toggles.constraints
	actor.reference_pose = toggles.reference
	actor.overlay.show_angles = toggles.angles
	actor.overlay.show_forces = toggles.forces

func _sample(reset := false, draw := true) -> void:
	if not doll:
		actor.sample(reset)
		return
	doll.animate(actor.frame * STEP, motion)
	if reset or not actor.enabled: actor.modifier.reset_dynamics()
	if actor.enabled: actor.modifier.step_simulation(STEP)
	if draw:
		doll.update_mesh()
		actor.redraw()

func _seek(target: int) -> void:
	accum = 0.0
	seek_target = target if target > 0 else -1
	actor.frame = 0
	_sample(true, target == 0)

func _advance() -> void:
	actor.frame = (actor.frame + 1) % duration
	_sample()

func _process(dt: float) -> void:
	if seek_target >= 0:
		# Bound work per draw so a long clip never blocks touch or a newer seek.
		var end := mini(actor.frame + 12, seek_target)
		while actor.frame < end:
			actor.frame += 1
			_sample(false, actor.frame == end)
		if actor.frame == seek_target:
			seek_target = -1
			_report(true)
	elif playing:
		accum = minf(accum + dt * speed, 4.0 * STEP)
		while accum >= STEP:
			accum -= STEP
			actor.frame = (actor.frame + 1) % duration
			_sample(false, accum < STEP)
	reports += dt
	if reports >= 0.12:
		reports = 0
		_report(false)

func _receive(args: Array) -> void:
	var cmd: Dictionary = JSON.parse_string(args[0])
	var value = cmd.get("value")
	match cmd.action:
		"orbit":
			yaw -= value[0] * 0.008
			pitch = clampf(pitch + value[1] * 0.006, -0.05, 1.2)
			_orbit()
			return
		"zoom":
			zoom = clampf(zoom * value, 0.52, 3.5)
			_orbit()
			return
		"camera": _reset_camera()
		"play": playing = value
		"speed": speed = clampf(value, 0.25, 2.0)
		"step":
			playing = false
			seek_target = -1
			_advance()
		"seek":
			playing = false
			_seek(clampi(int(value), 0, duration - 1))
		"restart": _seek(0)
		"motion":
			motion = int(value)
			_seek(0)
		"chain": chain = clampi(int(value), 0, actor.modifier.modifier_specs.size() - 1)
		"toggle":
			if toggles.has(cmd.key):
				toggles[cmd.key] = value
				_options()
				if cmd.key == "physics": _sample(true)
				else: actor.redraw()
		"tune":
			var id: String = actor.modifier.modifier_specs[chain].id
			if actor.profile.tune(id, cmd.key, value):
				_sample(true)
		"wind":
			actor.modifier.global_wind_velocity.x = clampf(value, -1.0, 1.0)
			if not playing: _sample(true)
		"reset":
			actor.profile.decode(initial)
			actor.modifier.global_wind_velocity = Vector3.ZERO
			_seek(0)
		"example": _open(false)
		"load": _open(true, bool(value))
		"save": bridge.kawaiiSave(JSON.stringify(actor.profile.document, "\t", false, true))
	_report(true)

func _report(full: bool) -> void:
	if not bridge: return
	var data := {"frame":actor.frame, "target":seek_target, "fps":Engine.get_frames_per_second(), "playing":playing}
	if full:
		var names := []
		for spec in actor.modifier.modifier_specs:
			names.append(spec.root_bone)
		var spec: Dictionary = actor.modifier.modifier_specs[chain]
		var values := {}
		for key in FIELDS:
			values[key] = float(spec[FIELDS[key]]) * (100.0 if key == "radius" else 1.0)
		values.wind = actor.modifier.global_wind_velocity.x
		data.merge({"values":values, "names":names, "chain":chain, "options":toggles, "motion":motion,
			"builtin":is_instance_valid(doll), "clip":actor.clip, "duration":duration, "speed":speed,
			"bones":actor.modifier.get_total_simulated_bones()})
	bridge.kawaiiReceive(JSON.stringify(data))
