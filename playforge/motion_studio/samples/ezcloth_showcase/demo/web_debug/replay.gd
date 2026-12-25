extends Node3D

# Playback is deliberately independent of the NM simulation and the browser
# frame rate. Only the captured step time belongs in the physics readout.
const IDS = [
	"sparrow_rogue", "countess_shogun", "countess_default", "gideon_default", "sparrow_default",
	"ten_01", "ten_02", "ten_03", "ten_05", "ten_06", "ten_07",
	"ten_09", "ten_10", "ten_12", "ten_13", "ten_14", "ten_16",
	"toon_hayakawa", "toon_ellen", "toon_firefly",
]
static func _is_ten_style(id: String) -> bool:
	return id.begins_with("ten_") or id.begins_with("toon_")
const TOON_SHADER_CODE := """shader_type spatial;
render_mode unshaded, %s;
uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_shadow : source_color, filter_linear_mipmap, repeat_enable;
uniform float use_shadow_tex = 0.0;
uniform vec4 shadow_tint : source_color = vec4(0.76, 0.72, 0.84, 1.0);
uniform vec3 light_dir = vec3(0.35, 0.65, 0.68);
uniform float cel_threshold = 0.12;
uniform float cel_softness = 0.08;
uniform float rim_strength = 0.22;
uniform float rim_power = 3.2;
uniform vec4 rim_color : source_color = vec4(0.95, 0.97, 1.0, 1.0);
uniform float is_hair = 0.0;
uniform float use_scissor = 0.0;
uniform float scissor_thresh = 0.45;
varying vec3 v_world_normal;
void vertex() {
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec4 base = texture(tex_albedo, UV);
	if (use_scissor > 0.5 && base.a < scissor_thresh) {
		discard;
	}
	vec3 n = normalize(v_world_normal);
	if (!FRONT_FACING) {
		n = -n;
	}
	vec3 l = normalize(light_dir);
	float ndl = dot(n, l);
	float ramp = smoothstep(cel_threshold - cel_softness, cel_threshold + cel_softness, ndl);
	vec3 sh_col = use_shadow_tex > 0.5 ? texture(tex_shadow, UV).rgb : (base.rgb * shadow_tint.rgb);
	vec3 col = mix(sh_col, base.rgb, ramp);
	vec3 vn = normalize(NORMAL);
	vec3 vv = normalize(VIEW);
	float fres = 1.0 - max(0.0, dot(vn, vv));
	if (is_hair > 0.5) {
		vec3 hv = normalize(l + vv);
		float spec = pow(max(0.0, dot(vn, hv)), 22.0) * smoothstep(0.0, 0.5, ramp);
		col += vec3(0.24, 0.25, 0.30) * spec;
	}
	float rim = smoothstep(0.62, 0.92, pow(fres, rim_power * 0.55));
	col += rim_color.rgb * rim * rim_strength * (0.45 + 0.55 * ramp);
	float contour = smoothstep(0.76, 0.94, fres);
	col = mix(col, base.rgb * 0.14 + vec3(0.04, 0.03, 0.05), contour * 0.35);
	ALBEDO = col;
}
"""
var _toon_shader_ds: Shader
var _toon_shader_ss: Shader
var cloth_materials: Array[Material] = []
var cloth_double_sided := true
var camera := Camera3D.new()
var rig := Skeleton3D.new()
const Turntable = preload("res://addons/paragon_materials/runtime/stage_turntable.gd")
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
var ten_stage_root := Node3D.new()
var ten_stage_rig := {}
var background_id := "ue4_studio"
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
const MAX_CHAR_COUNT := 30
var character_count := 1
var _char_mesh_nodes: Array[MeshInstance3D] = []
var _clones: Array[Dictionary] = [] # {"root": Node3D, "rig": Skeleton3D, "meshes": Array[Dictionary]}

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
	add_child(studio_root)
	add_child(ten_stage_root)
	_reset_camera()

func _reset_camera() -> void:
	turntable.rotation.y = 0.0
	yaw = 0.35
	pitch = 0.14
	height = 0.80 if _is_ten_style(model) else 0.91
	distance = 3.15 if _is_ten_style(model) else (3.65 if model == "gideon_default" else 3.45)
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
			distance = minf(20.0, distance * 1.1)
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
	var raw := await preload("web_asset.gd").fetch(self, "/replay/" + file + ".bin" + ("?v=toon5" if file.begins_with("toon_") else ""))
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
	var use_studio := not _is_ten_style(id)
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
		studio_root.visible = true
		ten_stage_root.visible = false
		camera.environment = stage_rig.studio_rig.env
	else:
		if ten_stage_rig.is_empty():
			ten_stage_rig = StageBackground.setup(ten_stage_root, camera, true, background_id)
		else:
			StageBackground.apply(ten_stage_rig, background_id)
		studio_root.visible = false
		ten_stage_root.visible = true
	materials = lib
	model = id
	clip_labels = data.get("labels", [])
	bind_model(data)
	return true

func _card_mode(mat: Material) -> void:
	var node: MeshInstance3D = card_nodes[mat]
	node.material_override = mat if translucent else opaque_cards[mat]
	if not _clones.is_empty():
		_sync_clones_from_rig()

func _get_toon_shader(double_sided: bool) -> Shader:
	if double_sided:
		if _toon_shader_ds == null:
			_toon_shader_ds = Shader.new()
			_toon_shader_ds.code = TOON_SHADER_CODE % "cull_disabled"
		return _toon_shader_ds
	if _toon_shader_ss == null:
		_toon_shader_ss = Shader.new()
		_toon_shader_ss.code = TOON_SHADER_CODE % "cull_back"
	return _toon_shader_ss

func set_double_sided(ds: bool) -> void:
	cloth_double_sided = ds
	for m in cloth_materials:
		if m is ShaderMaterial:
			(m as ShaderMaterial).shader = _get_toon_shader(ds)
		elif m is StandardMaterial3D:
			(m as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED if ds else BaseMaterial3D.CULL_BACK
	if not _clones.is_empty():
		_sync_clones_from_rig()

func _build_toon_material(sec: Dictionary, _node: MeshInstance3D) -> ShaderMaterial:
	var ds := cloth_double_sided if bool(sec.get("dynamic", false)) else bool(sec.get("double_sided", true))
	var mat := ShaderMaterial.new()
	mat.shader = _get_toon_shader(ds)
	var tex_bytes: Variant = sec.get("texture", PackedByteArray())
	if tex_bytes is PackedByteArray and not (tex_bytes as PackedByteArray).is_empty():
		var img := Image.new()
		if img.load_png_from_buffer(tex_bytes) == OK:
			mat.set_shader_parameter("tex_albedo", ImageTexture.create_from_image(img))
	var sh_bytes: Variant = sec.get("shadow_texture", PackedByteArray())
	if sh_bytes is PackedByteArray and not (sh_bytes as PackedByteArray).is_empty():
		var simg := Image.new()
		if simg.load_png_from_buffer(sh_bytes) == OK:
			mat.set_shader_parameter("tex_shadow", ImageTexture.create_from_image(simg))
			mat.set_shader_parameter("use_shadow_tex", 1.0)
	var sname := str(sec.get("name", "")).to_lower()
	var is_skin := ("face" in sname or "body" in sname or "skin" in sname or "head" in sname) and not ("hair" in sname or "cloth" in sname or "skirt" in sname)
	mat.set_shader_parameter("shadow_tint", Color(0.91, 0.77, 0.74, 1.0) if is_skin else Color(0.76, 0.73, 0.85, 1.0))
	mat.set_shader_parameter("is_hair", 1.0 if sec.kind == "hair" else 0.0)
	mat.set_shader_parameter("use_scissor", 1.0 if str(sec.get("alpha_mode", "opaque")) == "scissor" else 0.0)
	if bool(sec.get("dynamic", false)):
		cloth_materials.append(mat)
	return mat

func _material(sec: Dictionary, node: MeshInstance3D) -> Material:
	if bool(sec.get("toon", false)):
		return _build_toon_material(sec, node)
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
	var tex_bytes: Variant = sec.get("texture", PackedByteArray())
	if tex_bytes is PackedByteArray and not (tex_bytes as PackedByteArray).is_empty():
		var img := Image.new()
		if img.load_png_from_buffer(tex_bytes) == OK:
			mat.albedo_texture = ImageTexture.create_from_image(img)
			mat.albedo_color = Color.WHITE
			mat.roughness = 0.58 if sec.kind == "hair" else (0.65 if sec.kind == "skin" else 0.72)
			if sec.kind == "hair" and img.detect_alpha() != Image.ALPHA_NONE:
				var opaque := mat.duplicate() as StandardMaterial3D
				opaque.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
				cards.append(mat)
				card_nodes[mat] = node
				opaque_cards[mat] = opaque
				return mat if translucent else opaque
			return mat
	mat.roughness = 0.73
	var colors := {"hair":"59445f", "cloth":"288c9f", "eyelash":"221c26", "skin":"e5bfa8", "body":"8098ae"}
	mat.albedo_color = Color(colors.get(sec.kind, "a8b3bf"))
	return mat

func bind_model(data: Dictionary) -> void:
	_clear_clones()
	_char_mesh_nodes.clear()
	for child in rig.get_children():
		rig.remove_child(child)
		child.queue_free()
	rig.clear_bones()
	body_bone_count = data.bone_count
	dynamic.clear()
	cards.clear()
	card_nodes.clear()
	opaque_cards.clear()
	cloth_materials.clear()
	var skin := Skin.new()
	for i in data.bone_count:
		rig.add_bone(str(i))
		skin.add_bind(i, Transform3D.IDENTITY)
	for sec in data.sections:
		if str(sec.get("name", "")) == "PROCEDURAL_SKIRT":
			continue
		var node := MeshInstance3D.new()
		node.name = str(sec.get("name", ""))
		rig.add_child(node)
		_char_mesh_nodes.append(node)
		node.material_override = _material(sec, node)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_INDEX] = sec.indices
		if not sec.uvs.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = sec.uvs
		var outward := bool(sec.get("outward_normals", false))
		var tangents: PackedFloat32Array = sec.get("tangents", PackedFloat32Array()).duplicate()
		if tangents.size() == sec.vertices.size() * 4:
			if not outward:
				# The imported UE normal points opposite the Godot face normal.
				# Reverse tangent handedness as well to keep the bitangent stable.
				for i in range(3, tangents.size(), 4):
					tangents[i] = -tangents[i]
			arrays[Mesh.ARRAY_TANGENT] = tangents
		if sec.dynamic:
			var rest_normals: PackedVector3Array = sec.normals.duplicate()
			if not outward:
				for i in rest_normals.size():
					rest_normals[i] = -rest_normals[i]
			dynamic.append({
				"node": node,
				"arrays": arrays,
				"render_map": sec.get("render_map", PackedInt32Array()),
				"outward_normals": outward,
				"rest_vertices": sec.vertices,
				"rest_normals": rest_normals,
				"skin_bones": sec.get("skin_bones", PackedInt32Array()),
				"skin_weights": sec.get("skin_weights", PackedFloat32Array()),
			})
			continue
		arrays[Mesh.ARRAY_VERTEX] = sec.vertices
		var normals: PackedVector3Array = sec.normals.duplicate()
		if not outward:
			# The source meshes use the opposite winding from Godot.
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

func _normals(x: PackedVector3Array, ids: PackedInt32Array, flip := true) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(x.size())
	for k in range(0, ids.size(), 3):
		var a := ids[k]
		var b := ids[k+1]
		var c := ids[k+2]
		var n := (x[c]-x[a]).cross(x[b]-x[a]) if flip else (x[b]-x[a]).cross(x[c]-x[a])
		out[a] += n
		out[b] += n
		out[c] += n
	for i in out.size():
		var ls := out[i].length_squared()
		out[i] = out[i] / sqrt(ls) if ls > 1e-12 else Vector3.UP
	return out

func draw_frame(index: int) -> void:
	draw_sample(frames[index])
	shown = index

func draw_sample(sample: Dictionary) -> void:
	# Live cape joints have a hierarchy and are posed separately.
	for i in mini(sample.skin.size(), body_bone_count):
		rig.set_bone_pose(i, sample.skin[i])
	for k in sample.cloth.size():
		var dyn: Dictionary = dynamic[k]
		var arrays: Array = dyn.arrays
		var pts: PackedVector3Array = sample.cloth[k]
		var rmap: PackedInt32Array = dyn.get("render_map", PackedInt32Array())
		if not rmap.is_empty():
			var expanded := PackedVector3Array()
			expanded.resize(rmap.size())
			for i in rmap.size():
				expanded[i] = pts[rmap[i]]
			pts = expanded
		arrays[Mesh.ARRAY_VERTEX] = pts
		arrays[Mesh.ARRAY_NORMAL] = _normals(pts, arrays[Mesh.ARRAY_INDEX], not bool(dyn.get("outward_normals", false)))
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		dyn.node.mesh = mesh
	if wire.visible and not edges.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = sample.sim
		arrays[Mesh.ARRAY_INDEX] = edges
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
		wire.mesh = mesh

static func _crowd_offset(slot_idx: int) -> Vector3:
	if slot_idx <= 0:
		return Vector3.ZERO
	const SLOTS := [
		Vector3(0.0, 0.0, 0.0),
		# Row 0 (5-wide front curved arc, 1.55m spacing)
		Vector3(1.55, 0.0, -0.20), Vector3(-1.55, 0.0, -0.20),
		Vector3(3.10, 0.0, -0.65), Vector3(-3.10, 0.0, -0.65),
		# Row 1 (z = -2.10, lands cleanly in open sightline windows at 16°-20° yaw)
		Vector3(0.0, 0.0, -2.10), Vector3(-1.55, 0.0, -2.10), Vector3(1.55, 0.0, -2.10),
		Vector3(-3.10, 0.0, -2.10), Vector3(3.10, 0.0, -2.10), Vector3(4.65, 0.0, -2.10),
		# Row 2 (z = -4.20)
		Vector3(-0.78, 0.0, -4.20), Vector3(0.78, 0.0, -4.20), Vector3(-2.33, 0.0, -4.20),
		Vector3(2.33, 0.0, -4.20), Vector3(-3.88, 0.0, -4.20), Vector3(3.88, 0.0, -4.20),
		# Row 3 (z = -6.30)
		Vector3(0.0, 0.0, -6.30), Vector3(-1.55, 0.0, -6.30), Vector3(1.55, 0.0, -6.30),
		Vector3(-3.10, 0.0, -6.30), Vector3(3.10, 0.0, -6.30), Vector3(-4.65, 0.0, -6.30), Vector3(4.65, 0.0, -6.30),
		# Row 4 (z = -8.40)
		Vector3(-0.78, 0.0, -8.40), Vector3(0.78, 0.0, -8.40), Vector3(-2.33, 0.0, -8.40),
		Vector3(2.33, 0.0, -8.40), Vector3(-3.88, 0.0, -8.40), Vector3(3.88, 0.0, -8.40),
	]
	if slot_idx < SLOTS.size():
		return SLOTS[slot_idx]
	var extra := slot_idx - SLOTS.size()
	var row := int(extra / 6) + 5
	var col := extra % 6
	var xs := [0.0, -1.55, 1.55, -3.10, 3.10, 4.65]
	return Vector3(xs[col], 0.0, -2.10 * float(row))

func _clear_clones() -> void:
	for c in _clones:
		var r: Node3D = c.root
		if is_instance_valid(r):
			r.queue_free()
	_clones.clear()

func _rebuild_clones() -> void:
	character_count = clampi(character_count, 1, MAX_CHAR_COUNT)
	var need := character_count - 1
	if need <= 0 or _char_mesh_nodes.is_empty() or rig.get_bone_count() <= 0:
		_clear_clones()
		return
	var bc := rig.get_bone_count()
	if not _clones.is_empty():
		var first_rig: Skeleton3D = _clones[0].rig
		if not is_instance_valid(first_rig) or first_rig.get_bone_count() != bc or (_clones[0].meshes as Array).size() != _char_mesh_nodes.size():
			_clear_clones()
	while _clones.size() > need:
		var popped: Dictionary = _clones.pop_back()
		if is_instance_valid(popped.root):
			popped.root.queue_free()
	while _clones.size() < need:
		var c_root := Node3D.new()
		var c_rig := Skeleton3D.new()
		for bi in bc:
			c_rig.add_bone(rig.get_bone_name(bi))
			c_rig.set_bone_rest(bi, rig.get_bone_rest(bi))
		for bi in bc:
			var par := rig.get_bone_parent(bi)
			if par >= 0:
				c_rig.set_bone_parent(bi, par)
		c_root.add_child(c_rig)
		var mesh_pairs: Array[Dictionary] = []
		for src_m in _char_mesh_nodes:
			var dst_m := MeshInstance3D.new()
			dst_m.custom_aabb = src_m.custom_aabb if src_m.custom_aabb.size != Vector3.ZERO else AABB(Vector3(-3, -2, -3), Vector3(6, 6, 6))
			dst_m.mesh = src_m.mesh
			dst_m.skin = src_m.skin
			dst_m.material_override = src_m.material_override
			dst_m.visible = src_m.visible
			c_rig.add_child(dst_m)
			dst_m.skeleton = NodePath("..") if not src_m.skeleton.is_empty() else NodePath()
			mesh_pairs.append({"src": src_m, "dst": dst_m})
		add_child(c_root)
		_clones.append({"root": c_root, "rig": c_rig, "meshes": mesh_pairs})

func _update_clone_transforms(jump_y_val := 0.0) -> void:
	var use_table := character_count == 1
	turntable.visible = true
	for ch in turntable.get_children():
		if ch != rig and ch != wire and ch is Node3D:
			(ch as Node3D).visible = use_table
	var base_y := Turntable.TOP_Y if use_table else 0.0
	rig.position.y = base_y + jump_y_val
	wire.position.y = base_y + jump_y_val
	for i in _clones.size():
		var c: Dictionary = _clones[i]
		var r: Node3D = c.root
		var off := _crowd_offset(i + 1)
		r.position = Vector3(off.x, base_y + jump_y_val, off.z)
		r.rotation.y = turntable.rotation.y
		r.visible = rig.visible

func _sync_clones_from_rig() -> void:
	if _clones.is_empty():
		return
	var bc := rig.get_bone_count()
	for c in _clones:
		var c_rig: Skeleton3D = c.rig
		var n_b := mini(bc, c_rig.get_bone_count())
		for bi in n_b:
			c_rig.set_bone_pose(bi, rig.get_bone_pose(bi))
		for pair in c.meshes:
			var src_m: MeshInstance3D = pair.src
			var dst_m: MeshInstance3D = pair.dst
			if dst_m.mesh != src_m.mesh:
				dst_m.mesh = src_m.mesh
			if dst_m.skin != src_m.skin:
				dst_m.skin = src_m.skin
			var want_skel := NodePath("..") if not src_m.skeleton.is_empty() else NodePath()
			if dst_m.skeleton != want_skel:
				dst_m.skeleton = want_skel
			if dst_m.material_override != src_m.material_override:
				dst_m.material_override = src_m.material_override
			dst_m.visible = src_m.visible

func set_background(bg_id: String) -> void:
	if bg_id in StageBackground.BG_IDS:
		background_id = bg_id
		if _is_ten_style(model):
			if not ten_stage_rig.is_empty():
				StageBackground.apply(ten_stage_rig, background_id)
		elif not stage_rig.is_empty():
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
			distance = clampf(distance * float(cmd.get("zoom_factor",1)),0.35,20.0)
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
