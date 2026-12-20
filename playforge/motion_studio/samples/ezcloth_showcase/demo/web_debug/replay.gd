extends Node3D

# Playback is deliberately independent of the NM simulation and the browser
# frame rate. Only the captured step time belongs in the physics readout.
const IDS = ["sparrow_rogue", "countess_shogun", "countess_default", "gideon_default", "sparrow_default", "ten_02", "ten_03"]
var camera := Camera3D.new()
var rig := Skeleton3D.new()
var dynamic: Array[Dictionary] = []
var cards: Array[StandardMaterial3D] = []
var wire := MeshInstance3D.new()
var edges := PackedInt32Array()
var frames: Array = []
var model := ""
var generation := 0
var status := "ready"
var translucent := true
var playing := true
var speed := 1.0
var cursor := 0.0
var shown := -1
var yaw := 0.0
var pitch := 0.07
var height := 1.0
var distance := 3.15
var elapsed := 0.0

func _ready() -> void:
	add_child(camera)
	add_child(rig)
	add_child(wire)
	wire.visible = false
	var line := StandardMaterial3D.new()
	line.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line.albedo_color = Color("54ffda")
	line.no_depth_test = true
	wire.material_override = line
	camera.fov = 40
	camera.current = true
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("111d2c")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d5e1ff")
	env.ambient_light_energy = 0.64
	camera.environment = env
	for i in 2:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-33, 32 if i == 0 else -146, 0)
		light.light_color = Color("fff1df") if i == 0 else Color("afd5ff")
		light.light_energy = 1.35 if i == 0 else 1.05
		add_child(light)
	_reset_camera()

func _reset_camera() -> void:
	yaw = 2.48 if model == "sparrow_rogue" else 0.35
	pitch = 0.07
	height = 0.91
	distance = 3.35
	_orbit()

func _orbit() -> void:
	var center := Vector3(0, height, 0)
	camera.position = center + Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*distance
	camera.look_at(center)

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			yaw -= event.relative.x * 0.008
			pitch = clampf(pitch + event.relative.y * 0.006, -1.35, 1.35)
		elif event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			height = clampf(height + event.relative.y * distance * 0.001, -0.4, 2.5)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(0.35, distance / 1.1)
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(7, distance * 1.1)
	_orbit()

func _fetch(file: String) -> Dictionary:
	var raw := await preload("web_asset.gd").fetch(self, "/replay/" + file + ".bin")
	if raw.is_empty():
		return {}
	var data: Variant = bytes_to_var(raw)
	return data if data is Dictionary else {}

func select_clip(id: String, clip: int) -> void:
	if id not in IDS or clip < 0 or clip > 2:
		return
	generation += 1
	var token := generation
	frames.clear()
	shown = -1
	status = "loading"
	rig.visible = false
	wire.mesh = null
	if model != id:
		var data := await _fetch(id)
		if generation != token:
			return
		if not data.has("sections"):
			status = "error"
			return
		model = id
		bind_model(data)
		_reset_camera()
	var replay := await _fetch(id + "-" + str(clip))
	if generation != token:
		return
	frames = replay.get("frames", [])
	if frames.is_empty():
		status = "error"
		return
	cursor = 0
	rig.visible = true
	status = "playing"
	draw_frame(0)

func _card_mode(mat: StandardMaterial3D) -> void:
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS if translucent else BaseMaterial3D.TRANSPARENCY_DISABLED

func _material(sec: Dictionary) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.73
	var img := Image.new()
	if not sec.texture.is_empty() and img.load_webp_from_buffer(sec.texture) == OK:
		img.generate_mipmaps()
		mat.albedo_texture = ImageTexture.create_from_image(img)
	else:
		var colors := {"hair":"59445f", "cloth":"288c9f", "eyelash":"221c26", "skin":"e5bfa8", "body":"8098ae"}
		mat.albedo_color = Color(colors.get(sec.kind, "a8b3bf"))
	if sec.kind in ["hair","eyelash"] and mat.albedo_texture != null:
		cards.append(mat)
		_card_mode(mat)
	return mat

func bind_model(data: Dictionary) -> void:
	for child in rig.get_children():
		rig.remove_child(child)
		child.queue_free()
	rig.clear_bones()
	dynamic.clear()
	cards.clear()
	var skin := Skin.new()
	for i in data.bone_count:
		rig.add_bone(str(i))
		skin.add_bind(i, Transform3D.IDENTITY)
	for sec in data.sections:
		var node := MeshInstance3D.new()
		rig.add_child(node)
		node.material_override = _material(sec)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_INDEX] = sec.indices
		if not sec.uvs.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = sec.uvs
		if sec.dynamic:
			dynamic.append({"node":node, "arrays":arrays})
			continue
		arrays[Mesh.ARRAY_VERTEX] = sec.vertices
		# The source meshes use the opposite winding from Godot.
		var normals: PackedVector3Array = sec.normals.duplicate()
		for i in normals.size():
			normals[i] = -normals[i]
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_BONES] = sec.bones
		arrays[Mesh.ARRAY_WEIGHTS] = sec.weights
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		node.mesh = mesh
		node.skin = skin
		node.skeleton = NodePath("..")
		node.custom_aabb = AABB(Vector3(-3,-2,-3),Vector3(6,6,6))
	edges.clear()
	for i in range(0, data.wire.size(), 3):
		var a: int = data.wire[i]
		var b: int = data.wire[i+1]
		var c: int = data.wire[i+2]
		edges.append_array(PackedInt32Array([a,b,b,c,c,a]))

func _normals(x: PackedVector3Array, ids: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(x.size())
	for k in range(0, ids.size(), 3):
		var a := ids[k]
		var b := ids[k+1]
		var c := ids[k+2]
		var n := (x[c]-x[a]).cross(x[b]-x[a])
		out[a] += n
		out[b] += n
		out[c] += n
	for i in out.size():
		out[i] = out[i].normalized()
	return out

func draw_frame(index: int) -> void:
	draw_sample(frames[index])
	shown = index

func draw_sample(sample: Dictionary) -> void:
	for i in sample.skin.size():
		rig.set_bone_pose(i, sample.skin[i])
	for k in dynamic.size():
		var arrays: Array = dynamic[k].arrays
		arrays[Mesh.ARRAY_VERTEX] = sample.cloth[k]
		arrays[Mesh.ARRAY_NORMAL] = _normals(sample.cloth[k], arrays[Mesh.ARRAY_INDEX])
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		dynamic[k].node.mesh = mesh
	if wire.visible and not edges.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = sample.sim
		arrays[Mesh.ARRAY_INDEX] = edges
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
		wire.mesh = mesh

func command(cmd: Dictionary) -> void:
	match cmd.get("type"):
		"load": select_clip(str(cmd.id),int(cmd.clip))
		"seek":
			if not frames.is_empty():
				cursor = clampf(float(cmd.frame),0,frames.size()-1)
				playing = false
		"play": playing = bool(cmd.value)
		"speed": speed = clampf(float(cmd.value),0.1,2)
		"wire":
			wire.visible = bool(cmd.value)
			shown = -1
		"alpha":
			translucent = bool(cmd.value)
			for mat in cards:
				_card_mode(mat)
		"reset": _reset_camera()
		"set_camera":
			yaw -= float(cmd.get("orbit_dx",0))*0.008
			pitch = clampf(pitch + float(cmd.get("orbit_dy",0))*0.006,-1.35,1.35)
			distance = clampf(distance * float(cmd.get("zoom_factor",1)),0.35,7)
			height = clampf(height + float(cmd.get("pan_dy",0))*distance*0.001,-0.4,2.5)
			_orbit()

func _process(dt: float) -> void:
	if not OS.has_feature("web"):
		return
	var raw: String = JavaScriptBridge.eval("window.__gdDrainCmds()")
	if raw != "[]":
		for cmd in JSON.parse_string(raw):
			command(cmd)
	if not frames.is_empty():
		if playing:
			cursor = fmod(cursor + dt*60.0*speed, frames.size())
		if shown != int(cursor):
			draw_frame(int(cursor))
	elapsed += dt
	if elapsed > 0.05:
		elapsed = 0
		var state := {"status":status, "frame":shown, "count":frames.size(), "playing":playing,
			"model":model, "alpha":translucent, "wire":wire.visible, "cards":cards.size()}
		if shown >= 0:
			state.us = frames[shown].us
			state.particles = frames[shown].sim.size()
		JavaScriptBridge.eval("window.__gdPushState(" + JSON.stringify(state) + ")")
