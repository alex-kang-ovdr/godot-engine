extends Node3D

# Playback is deliberately independent of the NM simulation and the browser
# frame rate. Only the captured step time belongs in the physics readout.
const IDS = ["sparrow_rogue", "countess_shogun", "countess_default", "gideon_default", "sparrow_default", "ten_02", "ten_03"]
var camera := Camera3D.new()
var rig := Skeleton3D.new()
const Turntable = preload("turntable.gd")
var turntable := Turntable.new()
var body_bone_count := 0
var dynamic: Array[Dictionary] = []
const StageBackground = preload("res://addons/paragon_materials/runtime/stage_background.gd")
const Materials = preload("res://addons/paragon_materials/runtime/paragon_material_library.gd")
const TextureFiles = preload("web_asset.gd")
var cards: Array[Material] = []
var opaque_cards := {}
var card_nodes := {}
var materials: Materials
var studio_root := Node3D.new()
var stage_rig := {}
var background_id := "ue4_studio"
var ten_environment: Environment
var ten_lights := Node3D.new()
var clip_labels: Array = []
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
	add_child(turntable)
	turntable.camera = camera
	turntable.add_child(rig)
	turntable.add_child(wire)
	rig.position.y = Turntable.TOP_Y
	wire.position.y = Turntable.TOP_Y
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
	ten_environment = env
	camera.environment = env
	add_child(ten_lights)
	add_child(studio_root)
	for i in 2:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-33, 32 if i == 0 else -146, 0)
		light.light_color = Color("fff1df") if i == 0 else Color("afd5ff")
		light.light_energy = 1.35 if i == 0 else 1.05
		ten_lights.add_child(light)
	_reset_camera()

func _reset_camera() -> void:
	turntable.rotation.y = 0.0
	yaw = 0.35
	pitch = 0.14
	height = 0.91
	distance = 3.65 if model == "gideon_default" else 3.45
	_orbit()

func _orbit() -> void:
	var center := Vector3(0, height, 0)
	camera.position = center + Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*distance
	camera.look_at(center)

func _input(event: InputEvent) -> void:
	if turntable.handle_input(event):
		return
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

func _pointer_command(cmd: Dictionary) -> void:
	# Camera rays use the stretched logical viewport, not canvas backing pixels.
	var pos := Vector2(float(cmd.get("x", 0.0)), float(cmd.get("y", 0.0))) * get_viewport().get_visible_rect().size
	match str(cmd.get("phase", "move")):
		"start":
			turntable.begin_pointer(pos)
		"end":
			turntable.end_pointer()
		_:
			if turntable.drag_pointer(pos):
				return
			var dx := float(cmd.get("dx", 0.0))
			var dy := float(cmd.get("dy", 0.0))
			yaw -= dx * 0.008
			pitch = clampf(pitch + dy * 0.006, -1.35, 1.35)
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
		var ok := await prepare_model(id, data)
		if token != generation:
			return
		if not ok:
			status = "error"
			return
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

func _web_materials(id: String, token: int) -> Materials:
	var base := "/paragon_textures/"
	var list := await TextureFiles.fetch(self, base + id + "/files.json")
	if token != generation or list.is_empty():
		return null
	var paths: Variant = JSON.parse_string(list.get_string_from_utf8())
	if not paths is Array or paths.is_empty():
		return null
	var urls := {}
	for path in paths:
		if not path is String or path.get_base_dir() not in [id, "_shared"] or path.get_extension() not in ["png", "json"] or "\\" in path:
			return null
		urls[path] = base + path
	var inputs := await TextureFiles.fetch_all(self, urls)
	if token != generation or inputs.is_empty():
		return null
	# Decode with the same library as the desktop studio. Keep only GPU
	# textures alive after loading, not a second copy in the web filesystem.
	var folder := "user://paragon_textures"
	var saved: Array[String] = []
	for path in inputs:
		var target := folder.path_join(path)
		if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK:
			break
		var file := FileAccess.open(target, FileAccess.WRITE)
		if not file:
			break
		saved.append(target)
		var written := file.store_buffer(inputs[path])
		file.close()
		if not written:
			saved.pop_back()
			DirAccess.remove_absolute(target)
			break
	var lib := Materials.new()
	var ok := saved.size() == inputs.size() and lib.load_from_manifest(folder.path_join(id).path_join("materials.json"))
	for path in saved:
		DirAccess.remove_absolute(path)
	return lib if ok else null

func prepare_model(id: String, data: Dictionary, texture_root := "") -> bool:
	var use_studio := not id.begins_with("ten_")
	var lib: Materials
	if use_studio:
		if texture_root.is_empty():
			lib = await _web_materials(id, generation)
			if lib == null:
				return false
		else:
			lib = Materials.new()
			if not lib.load_from_manifest(texture_root.path_join(id).path_join("materials.json")):
				push_error(lib.last_error)
				return false
		if stage_rig.is_empty():
			stage_rig = StageBackground.setup(studio_root, camera, false, background_id)
		else:
			StageBackground.apply(stage_rig, background_id)
	studio_root.visible = use_studio
	ten_lights.visible = not use_studio
	camera.environment = stage_rig.studio_rig.env if use_studio and not stage_rig.is_empty() else ten_environment
	materials = lib
	model = id
	clip_labels = data.get("labels", [])
	bind_model(data)
	return true

func _card_mode(mat: Material) -> void:
	var node: MeshInstance3D = card_nodes[mat]
	node.material_override = mat if translucent else opaque_cards[mat]

func _material(sec: Dictionary, node: MeshInstance3D) -> Material:
	if materials:
		var shader := materials.get_material(sec.name)
		if shader:
			var mask := "tex_alpha" if sec.kind == "hair" else "tex_albedo"
			if sec.kind in ["hair", "eyelash"] and shader.get_shader_parameter(mask) is Texture2D:
				var opaque := shader.duplicate() as ShaderMaterial
				opaque.set_shader_parameter("use_" + mask, false)
				cards.append(shader)
				card_nodes[shader] = node
				opaque_cards[shader] = opaque
				if not translucent:
					return opaque
			return shader
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.73
	var colors := {"hair":"59445f", "cloth":"288c9f", "eyelash":"221c26", "skin":"e5bfa8", "body":"8098ae"}
	mat.albedo_color = Color(colors.get(sec.kind, "a8b3bf"))
	return mat

func bind_model(data: Dictionary) -> void:
	for child in rig.get_children():
		rig.remove_child(child)
		child.queue_free()
	rig.clear_bones()
	body_bone_count = data.bone_count
	dynamic.clear()
	cards.clear()
	card_nodes.clear()
	opaque_cards.clear()
	var skin := Skin.new()
	for i in data.bone_count:
		rig.add_bone(str(i))
		skin.add_bind(i, Transform3D.IDENTITY)
	for sec in data.sections:
		var node := MeshInstance3D.new()
		rig.add_child(node)
		node.material_override = _material(sec, node)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_INDEX] = sec.indices
		if not sec.uvs.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = sec.uvs
		var tangents: PackedFloat32Array = sec.get("tangents", PackedFloat32Array()).duplicate()
		if tangents.size() == sec.vertices.size() * 4:
			# The imported UE normal points opposite the Godot face normal.
			# Reverse tangent handedness as well to keep the bitangent stable.
			for i in range(3, tangents.size(), 4):
				tangents[i] = -tangents[i]
			arrays[Mesh.ARRAY_TANGENT] = tangents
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
	# Live cape joints have a hierarchy and are posed separately.
	for i in mini(sample.skin.size(), body_bone_count):
		rig.set_bone_pose(i, sample.skin[i])
	for k in sample.cloth.size():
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

func set_background(bg_id: String) -> void:
	if bg_id in StageBackground.BG_IDS:
		background_id = bg_id
		if not stage_rig.is_empty():
			StageBackground.apply(stage_rig, background_id)

func command(cmd: Dictionary) -> void:
	match cmd.get("type"):
		"set_background": set_background(str(cmd.get("value", "ue4_studio")))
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
		"pointer": _pointer_command(cmd)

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
			"model":model, "background":background_id, "labels":clip_labels, "alpha":translucent, "wire":wire.visible, "cards":cards.size(),
			"turntable_degrees": turntable.rotation_degrees.y}
		if shown >= 0:
			state.us = frames[shown].us
			state.particles = frames[shown].sim.size()
		JavaScriptBridge.eval("window.__gdPushState(" + JSON.stringify(state) + ")")
