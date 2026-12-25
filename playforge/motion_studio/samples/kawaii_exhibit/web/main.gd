extends Node3D

const Subject := preload("../demo/subject.gd")
const DemoSubject := preload("gallery_subject.gd")
@onready var gallery := $Gallery
var stage_index := 0
var subjects: Array[DemoSubject] = []
var home_paired := true
var floor_mesh: MeshInstance3D
var native_title: Label
const STEP := 1.0 / 60.0
const FIELDS := {"damping":"damping", "stiffness":"stiffness", "limitAngle":"limit_angle",
	"radius":"radius", "alpha":"alpha", "timeScale":"time_scale"}
var actor: Subject
var actors: Array[Subject] = []
var clips := {}
var defaults := {}
var paired := true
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
var bridge: JavaScriptObject
var callback: JavaScriptObject
var toggles := {"physics":true, "bones":false, "colliders":false, "constraints":false,
	"angles":false, "forces":false, "reference":false}

func _ready() -> void:
	_stage()
	get_viewport().size_changed.connect(func():
		if stage_index: _frame_stage())
	if OS.has_feature("web"):
		bridge = JavaScriptBridge.get_interface("window")
		callback = JavaScriptBridge.create_callback(_receive)
		bridge.kawaiiCommand = callback
	for anchor in [$GrayChan, $Kano]:
		var base := "res://local/kawaii-map/" + str(anchor.name)
		var subject := Subject.new()
		anchor.add_child(subject)
		var error := subject.load_character(base + ".bytes", base + "/graph.modifiers.json")
		if not error.is_empty():
			_fail(str(anchor.name) + ": " + error + ". Run prepare-models.mjs and prepare-graphs.mjs.")
			return
		var machine = JSON.parse_string(FileAccess.get_file_as_string(base + "/graph.st.json"))
		if not machine is Dictionary:
			_fail("Missing Motion Studio state machine for " + str(anchor.name))
			return
		var names: Array = []
		for id in machine.stateOrder:
			var state: Dictionary = machine.states[id]
			if not subject.player or not subject.player.has_animation(state.name):
				_fail("Missing animation " + str(state.name))
				return
			names.append(state.name)
		_register(subject, names)
		_play_clip(subject, names.find("Run") if names.has("Run") else 0)
	_select(0)
	_seek(0)
	if not bridge:
		native_title = Label.new()
		native_title.position = Vector2(16,12)
		add_child(native_title)
	_report(true)

func _fail(message: String) -> void:
	set_process(false)
	set_process_unhandled_input(false)
	push_error(message)
	if bridge: bridge.kawaiiError(message)
	else:
		var label := Label.new()
		label.text = message
		add_child(label)

func _register(subject: Subject, names: Array) -> void:
	actors.append(subject)
	clips[subject] = names
	defaults[subject] = subject.profile.document.duplicate(true)
	subject.show_limits = false
	subject.show_bones = false
	subject.show_constraints = false
	subject.redraw()

func _play_clip(subject: Subject, index: int) -> void:
	subject.clip = clips[subject][index]
	subject.modifier.set_modifier_state(subject.clip)
	subject.player.play(subject.clip)
	subject.player.advance(0)

func _unhandled_input(event: InputEvent) -> void:
	if bridge: return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_PAGEUP,KEY_PAGEDOWN,KEY_HOME,KEY_Q,KEY_E]:
			var offset := 1 if event.keycode in [KEY_PAGEDOWN, KEY_E] else -1
			_gallery(0 if event.keycode == KEY_HOME else posmod(stage_index + offset, gallery.menu.size()))
			_report(true)
			return
		if stage_index and event.keycode in [KEY_1, KEY_2, KEY_TAB]:
			_target(posmod(subjects.find(actor) + (-1 if event.keycode == KEY_1 else 1), subjects.size()))
			return
		match event.keycode:
			KEY_1, KEY_2: _select(event.keycode - KEY_1)
			KEY_3: _compare(not paired)
			KEY_SPACE: playing = not playing
			KEY_RIGHT: _receive([JSON.stringify({"action":"step"})])
			KEY_C: _receive([JSON.stringify({"action":"toggle","key":"colliders","value":not toggles.colliders})])
			KEY_TAB: _receive([JSON.stringify({"action":"motion","value":(motion + 1) % clips[actor].size()})])
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		yaw -= event.relative.x * 0.008
		pitch = clampf(pitch + event.relative.y * 0.006, -0.05, 1.2)
		_orbit()
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		zoom = clampf(zoom * (1.1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0/1.1), 0.52, 3.5)
		_orbit()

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
	floor_mesh = plane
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
	float pad = length(vec2(abs(xz.x) - 0.58, xz.y));
	float ring = 1.0 - smoothstep(0.002, 0.002 + edge, abs(pad - 0.49));
	float halo = 1.0 - smoothstep(0.47, 0.49 + edge, pad);
	vec3 base = vec3(0.07843,0.10588,0.18824);
	vec3 col = base + fade * (vec3(0.066,0.058,0.112) + line * vec3(0.089,0.082,0.144));
	col += vec3(0.045,0.026,0.084) * halo + vec3(0.23,0.18,0.39) * ring;
	col *= 1.0 - 0.57 * exp(-pad*pad*22.0);
	ALBEDO = col;
}"""
	var material := ShaderMaterial.new()
	material.shader = shader
	plane.material_override = material
	add_child(plane)

func _gallery(index: int) -> void:
	if index < 0 or index >= gallery.menu.size(): return
	if stage_index:
		gallery.stages[stage_index-1].visible = false
		for subject in subjects:
			clips.erase(subject)
			defaults.erase(subject)
			subject.free()
		subjects.clear()
	else:
		home_paired = paired
	stage_index = index
	if not index:
		paired = home_paired
		floor_mesh.show()
		_select(0)
		_seek(0)
		return
	for existing in actors: existing.hide()
	var entry: Dictionary = gallery.entries[index-1]
	var stage: Node3D = gallery.stages[index-1]
	stage.show()
	floor_mesh.hide()
	paired = true
	for i in entry.items.size():
		var data: Dictionary = entry.items[i]
		var anchor := stage.get_child(i)
		var subject := DemoSubject.new()
		anchor.add_child(subject)
		var err := subject.setup(data, gallery.copy_model(data.model), entry.id)
		if not err.is_empty():
			subject.free()
			_gallery(0)
			push_error("%s %s: %s" % [entry.title, data.label, err])
			if bridge: bridge.kawaiiError(err)
			return
		subjects.append(subject)
		clips[subject] = [subject.clip if subject.clip else ("Motion" if data.has("move") else "Pose")]
		defaults[subject] = subject.profile.document.duplicate(true)
	_target(0)
	_seek(0)

func _target(index: int) -> void:
	if index < 0 or index >= subjects.size(): return
	actor = subjects[index]
	chain = 0
	motion = 0
	duration = 240
	_read_options()
	_frame_stage()

func _frame_stage() -> void:
	var stage: Node3D = gallery.stages[stage_index-1]
	var selected_sign = actor.get_parent().get_meta("sign") if actor.get_parent().has_meta("sign") else null
	for subject in subjects:
		var anchor := subject.get_parent() as Node3D
		anchor.visible = paired or subject == actor
		if subject.hanger: subject.hanger.visible = anchor.visible
		if anchor.has_meta("sign"):
			var sign_node := anchor.get_meta("sign") as Node3D
			sign_node.visible = paired or selected_sign == sign_node
			sign_node.get_node("Caption").modulate = Color("64ffe1") if selected_sign == sign_node else Color.WHITE
		if anchor.visible: subject.redraw()
	stage.get_node("Board").visible = paired
	stage.get_node("Frame").visible = paired
	focus = stage.global_position if paired else actor.get_parent().global_position
	focus.y = 2.19 if paired else 1.05
	var viewport := get_viewport().get_visible_rect().size
	size = maxf(4.95 if paired else 2.65, (6.72 if paired else 2.5)*viewport.y/maxf(1,viewport.x))
	_reset_camera()

func _gallery_report() -> Dictionary:
	var labels := []
	var hint := "캐릭터를 선택하거나 기능별 비교 전시를 여세요."
	if stage_index:
		hint = gallery.entries[stage_index-1].hint
		for subject in subjects: labels.append(subject.slot.label)
	return {"index":stage_index, "list":gallery.menu, "labels":labels, "selected":subjects.find(actor),
		"compare":paired, "hint":hint}

func _open_file(has_settings: bool) -> void:
	var next := Subject.new()
	add_child(next)
	var problem := next.load_character("/tmp/model.glb", "/tmp/profile.json" if has_settings else "")
	if problem != "":
		next.free()
		bridge.kawaiiError(problem)
		return
	if stage_index: _gallery(0)
	if actors.size() == 3:
		var previous := actors.pop_back() as Subject
		clips.erase(previous)
		defaults.erase(previous)
		previous.free()
	_register(next, [next.clip if next.clip else "Swing"])
	_select(2)
	_seek(0)

func _select(index: int) -> void:
	actor = actors[index]
	chain = 0
	motion = maxi(0, clips[actor].find(actor.clip))
	_read_options()
	duration = 240
	if index == 2 and actor.clip:
		duration = maxi(2, roundi(actor.player.get_animation(actor.clip).length / STEP))
	_compare(paired)
	if index == 2:
		var bounds := AABB()
		for mesh in actor.find_children("*", "MeshInstance3D", true, false):
			if not mesh.skin or not mesh.mesh: continue
			var box: AABB = mesh.global_transform * mesh.get_aabb()
			bounds = bounds.merge(box) if bounds.has_surface() else box
		if bounds.has_surface():
			focus = bounds.get_center()
			size = maxf(0.25, maxf(bounds.size.x, bounds.size.y) * 1.42)
			_reset_camera()
	elif actor.frame >= duration:
		_seek(0)

func _read_options() -> void:
	toggles = {"physics":actor.enabled, "bones":actor.show_bones, "colliders":actor.show_limits,
		"constraints":actor.show_constraints, "angles":actor.overlay.show_angles,
		"forces":actor.overlay.show_forces, "reference":actor.reference_pose}

func _compare(value: bool) -> void:
	paired = value
	if stage_index:
		_frame_stage()
		return
	var custom := actors.find(actor) == 2
	for i in actors.size():
		actors[i].visible = actors[i] == actor or (paired and not custom and i < 2)
		if actors[i].visible: actors[i].redraw()
	focus = Vector3(0, 0.79, 0)
	size = 2.04
	if not paired and not custom:
		focus.x = actor.get_parent().position.x
		size = 1.89
	_reset_camera()

func _reset_camera() -> void:
	yaw = 0.0 if stage_index else 0.06
	pitch = 0.13 if stage_index else 0.075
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
	if stage_index:
		for subject in subjects:
			subject.frame = actor.frame
			subject.sample(reset, draw and subject.is_visible_in_tree())
		return
	if actors.find(actor) == 2:
		actor.sample(reset, draw)
		return
	for index in 2:
		var subject := actors[index]
		subject.frame = actor.frame
		subject.sample(reset, draw and subject.visible)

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

# Only the two demo graphs opt into the capsule comparison. Imported profiles
# retain their own limit definitions, including any authored tapered capsules.
func _capsule_mode(change := false, tapered := false) -> int:
	if stage_index or actors.find(actor) == 2: return -1
	var id: String = actor.modifier.modifier_specs[chain].id
	var original: Array = defaults[actor].modifiers[id].limits
	var limits: Array = actor.profile.document.modifiers[id].limits
	var mode := -1
	for i in original.size():
		if original[i].type != "Capsule": continue
		if change:
			limits[i] = original[i].duplicate(true)
			if tapered:
				limits[i].type = "TaperedCapsule"
				limits[i].radius0 = original[i].radius
				limits[i].radius1 = original[i].radius * 0.65
		mode = int(limits[i].type == "TaperedCapsule")
	if change and mode >= 0:
		actor.profile.emit_changed()
		actor.sample(true)
	return mode

func _receive(args: Array) -> void:
	var cmd: Dictionary = JSON.parse_string(args[0])
	var value = cmd.get("value")
	if actor.modifier.modifier_specs.is_empty() and cmd.action in ["chain","tune","toggle","reset","save","wind","taper"]: return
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
		"gallery": _gallery(int(value))
		"target": _target(int(value))
		"character":
			var was_custom := actors.find(actor) == 2
			_select(int(value))
			if was_custom: _seek(0)
		"compare": _compare(value)
		"taper": _capsule_mode(true, value)
		"motion":
			motion = int(value)
			_play_clip(actor, motion)
			_seek(0)
		"chain": chain = clampi(int(value), 0, actor.modifier.modifier_specs.size() - 1)
		"toggle":
			if toggles.has(cmd.key):
				toggles[cmd.key] = value
				_options()
				if cmd.key == "physics": actor.sample(true)
				else: actor.redraw()
		"tune":
			var id: String = actor.modifier.modifier_specs[chain].id
			if actor.profile.tune(id, cmd.key, value):
				actor.sample(true)
		"wind":
			actor.modifier.global_wind_velocity.x = clampf(value, -1.0, 1.0)
			if not playing: actor.sample(true)
		"reset":
			actor.profile.decode(defaults[actor])
			actor.modifier.global_wind_velocity = Vector3.ZERO
			_seek(0)
		"load": _open_file(bool(value))
		"save": bridge.kawaiiSave(JSON.stringify(actor.profile.document, "\t", false, true))
	_report(true)

func _report(full: bool) -> void:
	if not bridge:
		if full and native_title:
			native_title.text = "PgUp / PgDn    %02d / %02d    %s" % [stage_index, gallery.entries.size(), gallery.menu[stage_index].title]
		return
	var data := {"frame":actor.frame, "target":seek_target, "fps":Engine.get_frames_per_second(), "playing":playing}
	if full:
		var names := []
		for spec in actor.modifier.modifier_specs:
			names.append(spec.name if spec.name else spec.root_bone)
		var spec: Dictionary = actor.modifier.modifier_specs[chain] if not names.is_empty() else {}
		var values := {}
		for key in FIELDS:
			values[key] = float(spec.get(FIELDS[key],0)) * (100.0 if key == "radius" else 1.0)
		values.wind = actor.modifier.global_wind_velocity.x
		data.taper = _capsule_mode()
		data.gallery = _gallery_report()
		data.merge({"values":values, "names":names, "chain":chain, "options":toggles, "motion":motion,
			"character":3 if stage_index else actors.find(actor), "paired":paired, "clips":clips[actor], "duration":duration, "speed":speed,
			"bones":actor.modifier.get_total_simulated_bones()})
	bridge.kawaiiReceive(JSON.stringify(data))
