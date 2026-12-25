@tool
class_name KpsWorld
extends Node3D

## Godot reconstruction of the official KawaiiPhysics sample map (pafuhana1213/KawaiiPhysics v1.21.0,
## L_KawaiiPhysicsSample). Everything is driven by data captured from UE 5.6:
##   res://data/kps_scene.json                  (committed; cameras, labels, light, characters, KP settings, motion)
##   res://.local-assets/ue_export/*.glb         (local; environment + skinned characters + animations)
## The simulation is stepped manually at a fixed 1/60 s so a given UE capture frame is reproducible
## (also inside the editor, where this node runs as a tool script).

const KawaiiCodec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const KawaiiModifierScript := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
const DATA_PATH := "res://data/kps_scene.json"
const CALIBRATION_PATH := "res://data/kps_anim_calibration.json"
const EXPORT_DIR := "res://.local-assets/ue_export"
const GRID_SHADER := preload("res://scripts/kps_proto_grid.gdshader")
const STEP_DT := 1.0 / 60.0
const NEIGHBOR_RANGE_M := 13.0   # characters of neighbouring stages that are visible at the frame edges

var data: Dictionary = {}
var calibration: Dictionary = {}       # character key -> {anim, start_offset_s, rate, err_f060_cm, err_f120_cm}
var cameras: Dictionary = {}          # example id -> Camera3D
var characters: Array[Dictionary] = []  # built character runtimes
var step_index: int = 0
var load_errors: PackedStringArray = []

var _gltf: Dictionary = {}            # glb name -> {doc, state}
var _anims: Dictionary = {}           # anim name -> Animation
var _built_keys: Dictionary = {}      # character key -> runtime dict
var _active: Array[Dictionary] = []   # runtimes currently simulated/visible
var _env_root: Node3D
var _chars_root: Node3D


static func export_dir_abs() -> String:
	return ProjectSettings.globalize_path(EXPORT_DIR)


static func has_ue_export() -> bool:
	return FileAccess.file_exists(EXPORT_DIR + "/environment.glb")


func _exit_tree() -> void:
	for e in _gltf.values():
		if e.has("template") and is_instance_valid(e.template):
			e.template.free()
	_gltf.clear()


func load_data() -> bool:
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		load_errors.append("missing " + DATA_PATH)
		return false
	var parsed = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		load_errors.append("invalid " + DATA_PATH)
		return false
	data = parsed
	var cf := FileAccess.open(CALIBRATION_PATH, FileAccess.READ)
	if cf != null:
		var cal = JSON.parse_string(cf.get_as_text())
		if cal is Dictionary:
			calibration = cal
	return true


func build(with_environment: bool = true) -> bool:
	if data.is_empty() and not load_data():
		return false
	for c in get_children():
		c.free()
	cameras.clear()
	characters.clear()
	_built_keys.clear()
	_active.clear()
	_env_root = Node3D.new()
	_env_root.name = "Environment"
	add_child(_env_root)
	_chars_root = Node3D.new()
	_chars_root.name = "Characters"
	add_child(_chars_root)
	_build_lighting()
	_build_cameras()
	_build_texts()
	if with_environment:
		_build_environment()
	return load_errors.is_empty()


# ----------------------------------------------------------------------------- conversions
static func quat_from(arr: Array) -> Quaternion:
	return Quaternion(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3])).normalized()


static func vec_from(arr: Array) -> Vector3:
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))


## UE actors look down their local +X; Godot cameras/lights look down -Z, labels face +Z.
static func ue_forward_basis(q: Quaternion) -> Basis:
	return Basis(q) * Basis(Vector3.UP, -PI * 0.5)


static func ue_text_basis(q: Quaternion) -> Basis:
	return Basis(q) * Basis(Vector3.UP, PI * 0.5)


# ----------------------------------------------------------------------------- static content
func _build_lighting() -> void:
	var env := WorldEnvironment.new()
	env.name = "WorldEnvironment"
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.45, 0.68)
	sky_mat.sky_horizon_color = Color(0.70, 0.74, 0.80)
	sky_mat.ground_horizon_color = Color(0.55, 0.55, 0.55)
	sky_mat.ground_bottom_color = Color(0.25, 0.25, 0.27)
	sky.sky_material = sky_mat
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_ACES
	e.tonemap_exposure = 1.0
	env.environment = e
	add_child(env)
	for l in data.get("lights", []):
		if str(l.get("type", "")) != "directional":
			continue
		var sun := DirectionalLight3D.new()
		sun.name = "DirectionalLight"
		sun.basis = ue_forward_basis(quat_from(l.quat))
		sun.light_energy = 1.6
		sun.shadow_enabled = true
		sun.directional_shadow_max_distance = 60.0
		add_child(sun)


func _build_cameras() -> void:
	var root := Node3D.new()
	root.name = "Cameras"
	add_child(root)
	for c in data.get("cameras", []):
		var cam := Camera3D.new()
		cam.name = str(c.label)
		cam.keep_aspect = Camera3D.KEEP_WIDTH  # UE CameraComponent.FieldOfView is horizontal
		cam.fov = float(c.hfov_deg)
		cam.near = 0.1
		cam.far = 400.0
		cam.transform = Transform3D(ue_forward_basis(quat_from(c.quat)), vec_from(c.pos))
		cam.set_meta("example_id", str(c.id))
		root.add_child(cam)
		cameras[str(c.id)] = cam


func _build_texts() -> void:
	var root := Node3D.new()
	root.name = "Texts"
	add_child(root)
	for t in data.get("texts", []):
		var label := Label3D.new()
		label.text = str(t.text)
		label.font_size = 96
		label.outline_size = 0
		label.pixel_size = float(t.world_size_m) / 96.0 * 0.8
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.modulate = Color(0.92, 0.92, 0.92)
		label.double_sided = false
		label.shaded = false
		label.transform = Transform3D(ue_text_basis(quat_from(t.quat)), vec_from(t.pos))
		root.add_child(label)


func _gltf_entry(rel_path: String) -> Dictionary:
	if _gltf.has(rel_path):
		return _gltf[rel_path]
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var path := EXPORT_DIR + "/" + rel_path
	var err := doc.append_from_file(path, state)
	var entry := {"doc": doc, "state": state, "ok": err == OK}
	if err != OK:
		load_errors.append("glTF load failed (%d): %s" % [err, path])
	_gltf[rel_path] = entry
	return entry


## GLTFDocument.generate_scene() mutates the state (bone names get uniquified on every call:
## Root -> Root_2 ...), so each glb is generated once into a template that is duplicated per instance.
func _instantiate(rel_path: String) -> Node3D:
	var e := _gltf_entry(rel_path)
	if not bool(e.ok):
		return null
	if not e.has("template"):
		e["template"] = e.doc.generate_scene(e.state) as Node3D
		var fbx := EXPORT_DIR + "/" + rel_path.get_basename() + ".fbx"
		if FileAccess.file_exists(fbx):
			_repair_skin_weights(e.template, fbx)
	var tpl: Node3D = e.template
	return tpl.duplicate() as Node3D


func _build_environment() -> void:
	var env := _instantiate("environment.glb")
	if env == null:
		return
	env.name = "UE_Environment"
	_env_root.add_child(env)
	var grid_mat := ShaderMaterial.new()
	grid_mat.shader = GRID_SHADER
	for n in env.find_children("*", "", true, false):
		if n is Light3D or n is Camera3D:
			n.visible = false
		elif n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			var lname := str(mi.name).to_lower()
			if lname.begins_with("sm_skysphere") or lname.begins_with("sphere") or lname.find("arrow") >= 0:
				mi.visible = false
				continue
			for s in mi.mesh.get_surface_count():
				var m := mi.mesh.surface_get_material(s)
				if m != null and str(m.resource_name).begins_with("M_PrototypeGrid"):
					mi.set_surface_override_material(s, grid_mat)


## UE 5.6's glTF exporter corrupts skin weights of sections that use the variable bone-influence buffer
## (test_kano1 body: per-vertex weight sums 0..1459/255). If a sidecar FBX export of the same mesh exists
## (kps_pipeline.py ue-reexport-kano), copy its weights onto the glb vertices matched by position.
## FBX (UE-exported, Z-up, metres after Godot's unit conversion) maps to the glb frame as (x, z, -y).
func _repair_skin_weights(tpl: Node3D, fbx_path: String) -> void:
	var doc := FBXDocument.new()
	var st := FBXState.new()
	st.handle_binary_image = GLTFState.HANDLE_BINARY_DISCARD_TEXTURES  # only the skin data is needed
	if doc.append_from_file(fbx_path, st) != OK:
		load_errors.append("fbx load failed: " + fbx_path)
		return
	var src_root := doc.generate_scene(st) as Node3D
	var src_mi: MeshInstance3D = null
	for n in src_root.find_children("*", "MeshInstance3D", true, false):
		if (n as MeshInstance3D).skin != null:
			src_mi = n
			break
	var src_skel_nodes := src_root.find_children("*", "Skeleton3D", true, false)
	var dst_skel_nodes := tpl.find_children("*", "Skeleton3D", true, false)
	if src_mi == null or src_skel_nodes.is_empty() or dst_skel_nodes.is_empty():
		src_root.free()
		return
	var src_skel := src_skel_nodes[0] as Skeleton3D
	var dst_skel := dst_skel_nodes[0] as Skeleton3D
	# position hash of every source vertex -> [bones(8), weights(8)]
	const Q := 2000.0  # 0.5 mm cells
	var table := {}
	var sm := src_mi.mesh
	for s in sm.get_surface_count():
		var a := sm.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var b: PackedInt32Array = a[Mesh.ARRAY_BONES]
		var w: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
		var k := b.size() / maxi(1, v.size())
		for i in v.size():
			var p := v[i]
			var key := Vector3i(roundi(p.x * Q), roundi(p.z * Q), roundi(-p.y * Q))
			if table.has(key):
				continue
			var names := PackedStringArray()
			var ws := PackedFloat32Array()
			for j in k:
				var wt := w[i * k + j]
				if wt <= 0.0:
					continue
				names.append(src_skel.get_bone_name(src_mi.skin.get_bind_bone(b[i * k + j])))
				ws.append(wt)
			table[key] = [names, ws]
	src_root.free()
	var fixed := 0
	var missing := 0
	for n in tpl.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.skin == null or mi.mesh == null:
			continue
		var bind_of := {}  # bone name -> bind index
		for bi in mi.skin.get_bind_count():
			bind_of[dst_skel.get_bone_name(mi.skin.get_bind_bone(bi))] = bi
		var old := mi.mesh
		var mesh := ArrayMesh.new()
		for s in old.get_surface_count():
			var a := old.surface_get_arrays(s)
			var fmt: int = old.surface_get_format(s)
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var b: PackedInt32Array = a[Mesh.ARRAY_BONES]
			var w: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			var k := b.size() / maxi(1, v.size())
			for i in v.size():
				var p := v[i]
				var hit = table.get(Vector3i(roundi(p.x * Q), roundi(p.y * Q), roundi(p.z * Q)))
				if hit == null:
					missing += 1
					continue
				var names: PackedStringArray = hit[0]
				var ws: PackedFloat32Array = hit[1]
				var total := 0.0
				for j in k:
					var ok := j < names.size() and bind_of.has(names[j])
					b[i * k + j] = int(bind_of[names[j]]) if ok else 0
					w[i * k + j] = ws[j] if ok else 0.0
					total += w[i * k + j]
				if total > 0.0:
					for j in k:
						w[i * k + j] /= total
				fixed += 1
			a[Mesh.ARRAY_BONES] = b
			a[Mesh.ARRAY_WEIGHTS] = w
			var keep: int = fmt & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
			for c in 4:
				var shift: int = Mesh.ARRAY_FORMAT_CUSTOM_BASE + c * Mesh.ARRAY_FORMAT_CUSTOM_BITS
				keep |= fmt & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << shift)
			mesh.add_surface_from_arrays(old.surface_get_primitive_type(s), a, [], {}, keep)
			mesh.surface_set_material(s, old.surface_get_material(s))
			mesh.surface_set_name(s, old.surface_get_name(s))
		mi.mesh = mesh
	print("KpsWorld: skin weights repaired from %s (%d vertices, %d unmatched)" % [fbx_path.get_file(), fixed, missing])
	if missing > 0:
		load_errors.append("skin repair: %d unmatched vertices (%s)" % [missing, fbx_path.get_file()])


# ----------------------------------------------------------------------------- characters
func characters_for_example(example_id: String, include_neighbors: bool = true) -> Array:
	var cam_data: Dictionary = {}
	for c in data.get("cameras", []):
		if str(c.id) == example_id:
			cam_data = c
	if cam_data.is_empty():
		return []
	var stage := vec_from(cam_data.stage_pos)
	var out: Array = []
	for ch in data.get("characters", []):
		if str(ch.example) == example_id:
			out.append(ch)
		elif include_neighbors and not ch.track.is_empty():
			var p := Vector3(float(ch.track[0][1]), float(ch.track[0][2]), float(ch.track[0][3]))
			if p.y >= stage.y - 0.5 and p.y <= stage.y + 7.5 and absf(p.z - stage.z) <= NEIGHBOR_RANGE_M:
				out.append(ch)
	return out


func _animation(name: String) -> Animation:
	if name == "":
		return null
	if _anims.has(name):
		return _anims[name]
	var scene := _instantiate("anims/%s.glb" % name)
	var anim: Animation = null
	if scene != null:
		for ap in scene.find_children("*", "AnimationPlayer", true, false):
			var player := ap as AnimationPlayer
			for an in player.get_animation_list():
				anim = player.get_animation(an).duplicate(true)
				break
			if anim != null:
				break
		scene.free()
	if anim != null:
		anim.loop_mode = Animation.LOOP_LINEAR
	else:
		load_errors.append("animation not found: " + name)
	_anims[name] = anim
	return anim


func _retarget_animation(src: Animation, root: Node, skel: Skeleton3D) -> Animation:
	var anim := src.duplicate(true) as Animation
	var skel_path := root.get_path_to(skel)
	var unresolved := 0
	for t in range(anim.get_track_count() - 1, -1, -1):
		var p := anim.track_get_path(t)
		if p.get_subname_count() == 0:
			anim.remove_track(t)
			continue
		var bone := str(p.get_subname(0))
		if skel.find_bone(bone) < 0:
			unresolved += 1
			anim.remove_track(t)
			continue
		anim.track_set_path(t, NodePath(str(skel_path) + ":" + bone))
	if unresolved > 0:
		push_warning("KpsWorld: %d animation tracks without matching bones" % unresolved)
	return anim


func build_character(ch: Dictionary) -> Dictionary:
	var key := str(ch.key)
	if _built_keys.has(key):
		return _built_keys[key]
	var cal: Dictionary = calibration.get(key, {})
	var rt := {"data": ch, "key": key, "root": null, "skeleton": null, "player": null, "modifier": null, "anim": "", "chains": 0,
		"anim_offset": float(cal.get("start_offset_s", 0.0)), "anim_rate": float(cal.get("rate", 1.0)), "calibration": cal}
	_built_keys[key] = rt
	if str(ch.glb) == "":
		return rt
	var inst := _instantiate("characters/%s.glb" % ch.glb)
	if inst == null:
		return rt
	inst.name = key.replace("/", "__")
	_chars_root.add_child(inst)
	rt.root = inst
	var skels := inst.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		load_errors.append("no Skeleton3D in " + str(ch.glb))
		return rt
	var skel := skels[0] as Skeleton3D
	rt.skeleton = skel
	var anim_name := str(cal.get("anim", ch.base_anim)) if not cal.is_empty() else str(ch.base_anim)
	var src_anim := _animation(anim_name)
	if src_anim != null:
		var player := AnimationPlayer.new()
		player.name = "KpsAnim"
		inst.add_child(player)
		player.root_node = player.get_path_to(inst)
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		var lib := AnimationLibrary.new()
		lib.add_animation("base", _retarget_animation(src_anim, inst, skel))
		player.add_animation_library("kps", lib)
		rt.player = player
		rt.anim = "kps/base"
	var parsed := KawaiiCodec.parse_document(ch.modifiers)
	if bool(parsed.get("ok", false)) and not parsed.modifiers.is_empty():
		var mod: KawaiiPhysicsModifier = KawaiiModifierScript.new()
		mod.name = "KawaiiPhysics"
		# Driven synchronously by step(): Skeleton3D.advance() in MANUAL mode only defers the update, so
		# several steps per frame would collapse into one. Inactive modifier + explicit step_simulation().
		mod.active = false
		skel.add_child(mod)
		mod.set_modifiers(parsed.modifiers)
		rt.modifier = mod
		rt.chains = mod.get_chain_count()
	return rt


func activate_example(example_id: String, include_neighbors: bool = true) -> Array[Dictionary]:
	for rt in _active:
		if rt.root != null:
			rt.root.visible = false
	_active.clear()
	for ch in characters_for_example(example_id, include_neighbors):
		var rt := build_character(ch)
		_active.append(rt)
		if rt.root != null:
			rt.root.visible = true
	characters = _active
	reset_simulation()
	return _active


func active_runtimes() -> Array[Dictionary]:
	return _active


func reset_simulation() -> void:
	step_index = 0
	for rt in _active:
		_apply_track(rt, 0)
		if rt.skeleton != null:
			rt.skeleton.reset_bone_poses()
		if rt.player != null:
			rt.player.play(rt.anim)
			rt.player.speed_scale = float(rt.anim_rate)
			rt.player.seek(float(rt.anim_offset), true)
		if rt.modifier != null:
			rt.modifier.reset_dynamics()
			rt.modifier.set("_has_prev_skel_xf", false)


func _apply_track(rt: Dictionary, step: int) -> void:
	if rt.root == null:
		return
	var track: Array = rt.data.track
	if track.is_empty():
		return
	# UE recorded component transforms from its 3rd game tick on (frame index = tick - 2).
	var idx := clampi(step - 2, 0, track.size() - 1)
	var f: Array = track[idx]
	var sc: Array = rt.data.get("scale", [1.0, 1.0, 1.0])
	var basis := Basis(Quaternion(float(f[4]), float(f[5]), float(f[6]), float(f[7])).normalized()).scaled_local(Vector3(float(sc[0]), float(sc[1]), float(sc[2])))
	rt.root.global_transform = Transform3D(basis, Vector3(float(f[1]), float(f[2]), float(f[3])))


func step(count: int = 1) -> void:
	for _i in count:
		step_index += 1
		for rt in _active:
			_apply_track(rt, step_index)
			if rt.skeleton == null:
				continue
			# Input pose = rest + animation at t (un-keyed KP bones must not keep last step's result).
			rt.skeleton.reset_bone_poses()
			if rt.player != null:
				rt.player.advance(STEP_DT)
			if rt.modifier != null:
				rt.modifier.step_simulation(STEP_DT)


func simulate_to(steps: int) -> void:
	if steps < step_index:
		reset_simulation()
	step(steps - step_index)


func capture_frames() -> Array:
	return data.get("capture_frames", [])


func sim_steps_for_frame(frame: int) -> int:
	for cf in capture_frames():
		if int(cf.frame) == frame:
			return int(cf.sim_steps)
	return frame + 2


func example_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for c in data.get("cameras", []):
		out.append(str(c.id))
	return out


func example_info(example_id: String) -> Dictionary:
	for e in data.get("examples", []):
		if str(e.id) == example_id:
			return e
	return {}
