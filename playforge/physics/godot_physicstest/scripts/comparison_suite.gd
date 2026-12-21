extends SceneTree

# PlayForge vs Havok 2025.1 — 1:1 Visual Side-by-Side Comparison Suite (CMP01..CMP15)
# Ported 1:1 from OVERDARE MaxForceDemo (TC01..TC19) & PhysicsDemo TeamProfileServerTest
# Guarantees:
#   - Identical SI coordinates (1m = 100cm), part sizes, RGB colors, reference guide bars
#   - Identical fixed camera pose (cam_pos, cam_target, fov=60 deg) at 1280x720
#   - Identical fixed-dt (60 Hz) simulation & deterministic freezeTick capture
#   - Identical engine-neutral L2 Velocity Actuator (body_apply_central_impulse) working on both Jolt & Havok
# Usage:
#   godot --fixed-fps 60 --rendering-driver opengl3 --path <godot_physicstest> --script res://scripts/comparison_suite.gd -- --out=<dir> --tag=jolt|havok --cmp=all

const DT := 1.0 / 60.0
const G_DEFAULT := 9.8
const DemoBuilderScript = preload("res://scripts/demo_builder.gd")

var _started := false
var _engine_name := ""
var _tag := "jolt"
var _out_dir := ""
var _filter_set := {}

var _root_node: Node3D
var _cam: Camera3D
var _scene_node: Node3D
var _space: RID
var _rids: Array = []
var _vis_sync: Array = []    # [{body: RID, mesh: Node3D, name: String}]
var _lv_items: Array = []    # [{body: RID, mass: float, gravity: float, target: Vector3, mf: float, lim: bool, mode: String, axis: Vector3, pu: Vector3, pv: Vector3, ref_body: RID, enabled: bool, rot_local: Basis, use_body_basis: bool}]
var _telemetry := {}

const SCENARIO_LIST := [
	"CMP01", "CMP02", "CMP03", "CMP04", "CMP05",
	"CMP06", "CMP07", "CMP08", "CMP09", "CMP10",
	"CMP11", "CMP12", "CMP13", "CMP14", "CMP15",
	"CMP16", "CMP17", "CMP18", "CMP19", "CMP20",
	"CMP21", "CMP22", "CMP23", "CMP24", "CMP25",
]

func _initialize() -> void:
	_engine_name = str(ProjectSettings.get_setting("physics/3d/physics_engine", "Jolt Physics"))
	_tag = "havok" if _engine_name == "HavokPhysics" else "jolt"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out_dir = arg.substr(6)
		elif arg.begins_with("--tag="):
			_tag = arg.substr(6)
		elif arg.begins_with("--cmp="):
			var v := arg.substr(6)
			if v != "all" and v != "":
				for part in v.split(","):
					_filter_set[part.strip_edges()] = true
	if _out_dir == "":
		_out_dir = OS.get_user_data_dir().path_join("cmp_out")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	print("[CMP] Starting Comparison Suite | Engine=%s Tag=%s Out=%s" % [_engine_name, _tag, _out_dir])

	_root_node = Node3D.new()
	_root_node.name = "ComparisonRoot"
	root.add_child(_root_node)

	# Studio lighting & dark background matching PhysicsTests visual aesthetic
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.06, 0.08, 0.13)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.80, 0.90)
	env.ambient_light_energy = 0.55
	we.environment = env
	_root_node.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.25
	sun.shadow_enabled = false
	sun.rotation_degrees = Vector3(-42, -32, 0)
	_root_node.add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.45
	fill.light_color = Color(0.70, 0.82, 1.0)
	fill.rotation_degrees = Vector3(-20, 140, 0)
	_root_node.add_child(fill)

	_cam = Camera3D.new()
	_cam.fov = 60.0
	_cam.near = 0.1
	_cam.far = 300.0
	_cam.current = true
	_root_node.add_child(_cam)

func _physics_process(_delta: float) -> bool:
	if not _started:
		_started = true
		_run_all()
	return false

func _clear_scene() -> void:
	if _scene_node and is_instance_valid(_scene_node):
		_scene_node.queue_free()
		_scene_node = null
	for idx in range(_rids.size() - 1, -1, -1):
		var r: RID = _rids[idx]
		if r.is_valid():
			PhysicsServer3D.free_rid(r)
	_rids.clear()
	_vis_sync.clear()
	_lv_items.clear()
	_space = RID()

func _begin_scene(gravity: float, cam_pos: Vector3, cam_target: Vector3, add_floor: bool = true) -> void:
	_clear_scene()
	_scene_node = Node3D.new()
	_root_node.add_child(_scene_node)
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)
	PhysicsServer3D.area_set_param(_space, PhysicsServer3D.AREA_PARAM_GRAVITY, gravity)
	PhysicsServer3D.area_set_param(_space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0, -1, 0))
	_rids.append(_space)
	_cam.look_at_from_position(cam_pos, cam_target, Vector3.UP)
	if add_floor:
		_spawn_box("ArenaFloor", Vector3(0, -0.5, 0), Vector3(60, 1.0, 60), 0.0, Color(0.11, 0.14, 0.21), 0.5, 0.0, 1, 1, false)

func _make_mat(col: Color, unshaded: bool = false, alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(col.r, col.g, col.b, alpha)
	m.roughness = 0.45
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if unshaded else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	if alpha < 0.99:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m

func _add_ref_bar(pos: Vector3, size: Vector3, col: Color, label: String = "", alpha: float = 0.92) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _make_mat(col, true, alpha)
	mi.position = pos
	_scene_node.add_child(mi)
	if label != "":
		var l3 := Label3D.new()
		l3.text = label
		l3.font_size = 28
		l3.pixel_size = 0.012
		l3.modulate = col.lightened(0.25)
		l3.outline_size = 6
		l3.outline_modulate = Color(0.03, 0.05, 0.09)
		l3.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l3.position = pos + Vector3(size.x * 0.48, 0.35, 0.0)
		_scene_node.add_child(l3)

func _spawn_box(name: String, pos: Vector3, size: Vector3, mass: float, col: Color, friction: float = 0.3, bounce: float = 0.0, layer: int = 1, mask: int = 1, track: bool = true, tag_text: String = "") -> Dictionary:
	var shape := PhysicsServer3D.box_shape_create()
	PhysicsServer3D.shape_set_data(shape, size * 0.5)
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC if mass <= 0.0 else PhysicsServer3D.BODY_MODE_RIGID)
	PhysicsServer3D.body_add_shape(body, shape)
	PhysicsServer3D.body_set_space(body, _space)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, pos))
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_FRICTION, friction)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_BOUNCE, bounce)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP, 0.0)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP, 0.0)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP_MODE, PhysicsServer3D.BODY_DAMP_MODE_REPLACE)
	if mass > 0.0:
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_MASS, mass)
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_CAN_SLEEP, false)
	PhysicsServer3D.body_set_collision_layer(body, layer)
	PhysicsServer3D.body_set_collision_mask(body, mask)
	_rids.append(shape); _rids.append(body)

	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _make_mat(col)
	mi.position = pos
	_scene_node.add_child(mi)
	if tag_text != "":
		var l3 := Label3D.new()
		l3.text = tag_text
		l3.font_size = 24
		l3.pixel_size = 0.010
		l3.modulate = Color(0.95, 0.98, 1.0)
		l3.outline_size = 6
		l3.outline_modulate = Color(0.03, 0.05, 0.10)
		l3.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l3.position = Vector3(0, size.y * 0.5 + 0.42, 0)
		mi.add_child(l3)
	if track:
		_vis_sync.append({"body": body, "mesh": mi, "name": name})
	return {"body": body, "shape": shape, "mesh": mi, "mass": mass}

func _spawn_capsule(name: String, pos: Vector3, radius: float, height: float, mass: float, col: Color, friction: float = 0.4, track: bool = true) -> Dictionary:
	var shape := PhysicsServer3D.capsule_shape_create()
	PhysicsServer3D.shape_set_data(shape, {"radius": radius, "height": height})
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC if mass <= 0.0 else PhysicsServer3D.BODY_MODE_RIGID)
	PhysicsServer3D.body_add_shape(body, shape)
	PhysicsServer3D.body_set_space(body, _space)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, pos))
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_FRICTION, friction)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_BOUNCE, 0.0)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP, 0.0)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP, 0.05)
	if mass > 0.0:
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_MASS, mass)
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_CAN_SLEEP, false)
	PhysicsServer3D.body_set_collision_layer(body, 1)
	PhysicsServer3D.body_set_collision_mask(body, 1)
	_rids.append(shape); _rids.append(body)

	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = radius
	cm.height = height
	mi.mesh = cm
	mi.material_override = _make_mat(col)
	mi.position = pos
	_scene_node.add_child(mi)
	if track:
		_vis_sync.append({"body": body, "mesh": mi, "name": name})
	return {"body": body, "shape": shape, "mesh": mi, "mass": mass}

func _add_pin(a: Dictionary, b: Dictionary, world_pivot: Vector3) -> void:
	var xa: Transform3D = PhysicsServer3D.body_get_state(a.body, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var xb: Transform3D = PhysicsServer3D.body_get_state(b.body, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var j := PhysicsServer3D.joint_create()
	PhysicsServer3D.joint_make_pin(j, a.body, xa.affine_inverse() * world_pivot, b.body, xb.affine_inverse() * world_pivot)
	PhysicsServer3D.joint_disable_collisions_between_bodies(j, true)
	_rids.append(j)

func _spawn_ragdoll(prefix: String, base_pos: Vector3) -> Dictionary:
	# 10-part articulated humanoid ragdoll (~82kg total), 1:1 pin-jointed for Jolt & Havok parity
	var col_torso := Color(0.24, 0.72, 0.96)
	var col_limb := Color(0.95, 0.74, 0.32)
	var col_head := Color(0.96, 0.85, 0.70)
	var pelvis := _spawn_box(prefix + "_Pelvis", base_pos + Vector3(0, 0.0, 0), Vector3(0.36, 0.24, 0.24), 16.0, col_torso, 0.4)
	var torso  := _spawn_box(prefix + "_Torso",  base_pos + Vector3(0, 0.42, 0), Vector3(0.40, 0.48, 0.26), 24.0, col_torso, 0.4)
	var head   := _spawn_capsule(prefix + "_Head", base_pos + Vector3(0, 0.84, 0), 0.14, 0.30, 6.0, col_head, 0.4)
	var l_arm  := _spawn_capsule(prefix + "_LArm", base_pos + Vector3(-0.34, 0.42, 0), 0.08, 0.52, 5.0, col_limb, 0.4)
	var r_arm  := _spawn_capsule(prefix + "_RArm", base_pos + Vector3( 0.34, 0.42, 0), 0.08, 0.52, 5.0, col_limb, 0.4)
	var l_thi  := _spawn_capsule(prefix + "_LThi", base_pos + Vector3(-0.14, -0.34, 0), 0.10, 0.44, 7.0, col_limb, 0.4)
	var r_thi  := _spawn_capsule(prefix + "_RThi", base_pos + Vector3( 0.14, -0.34, 0), 0.10, 0.44, 7.0, col_limb, 0.4)
	var l_shn  := _spawn_capsule(prefix + "_LShn", base_pos + Vector3(-0.14, -0.78, 0), 0.08, 0.44, 6.0, col_limb, 0.4)
	var r_shn  := _spawn_capsule(prefix + "_RShn", base_pos + Vector3( 0.14, -0.78, 0), 0.08, 0.44, 6.0, col_limb, 0.4)
	_add_pin(pelvis, torso, base_pos + Vector3(0, 0.16, 0))
	_add_pin(torso, head, base_pos + Vector3(0, 0.68, 0))
	_add_pin(torso, l_arm, base_pos + Vector3(-0.24, 0.58, 0))
	_add_pin(torso, r_arm, base_pos + Vector3( 0.24, 0.58, 0))
	_add_pin(pelvis, l_thi, base_pos + Vector3(-0.14, -0.12, 0))
	_add_pin(pelvis, r_thi, base_pos + Vector3( 0.14, -0.12, 0))
	_add_pin(l_thi, l_shn, base_pos + Vector3(-0.14, -0.56, 0))
	_add_pin(r_thi, r_shn, base_pos + Vector3( 0.14, -0.56, 0))
	return pelvis

func _add_lv(entry: Dictionary) -> Dictionary:
	_lv_items.append(entry)
	return entry

func _step_lvs(gravity: float) -> void:
	var g_vec := Vector3(0.0, -gravity, 0.0)
	for it in _lv_items:
		if not it.get("enabled", true):
			continue
		var body: RID = it.body
		var mass: float = it.mass
		var mf: float = it.mf
		if is_nan(mf) or mf < 0.0:
			mf = 0.0
		var ref_vel := Vector3.ZERO
		if it.has("ref_body") and (it.ref_body as RID).is_valid():
			ref_vel = PhysicsServer3D.body_get_state(it.ref_body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		var v_cur: Vector3 = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		var v_free := v_cur + g_vec * DT - ref_vel
		var tgt: Vector3 = it.target
		if it.get("use_body_basis", false):
			var xf: Transform3D = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var rot_loc: Basis = it.get("rot_local", Basis.IDENTITY)
			tgt = (xf.basis * rot_loc) * tgt
		elif it.has("rot_local"):
			var rot_loc2: Basis = it.rot_local
			tgt = rot_loc2 * tgt
		var mode: String = it.get("mode", "Vector")
		var dv := Vector3.ZERO
		if mode == "Vector":
			dv = tgt - v_free
		elif mode == "Line":
			var u: Vector3 = (it.axis as Vector3).normalized()
			dv = u * (tgt.dot(u) - v_free.dot(u))
		elif mode == "Plane":
			var u: Vector3 = (it.pu as Vector3).normalized()
			var w: Vector3 = (it.pv as Vector3).normalized()
			dv = u * (tgt.dot(u) - v_free.dot(u)) + w * (tgt.dot(w) - v_free.dot(w))
		var f_req := (mass / DT) * dv
		if it.get("lim", true) and is_finite(mf):
			var mag := f_req.length()
			if mag > mf and mag > 1e-9:
				f_req = f_req * (mf / mag)
		PhysicsServer3D.body_apply_central_impulse(body, f_req * DT)

func _sync_visuals() -> void:
	for v in _vis_sync:
		var xf: Transform3D = PhysicsServer3D.body_get_state(v.body, PhysicsServer3D.BODY_STATE_TRANSFORM)
		(v.mesh as Node3D).transform = xf

func _rgb(r: int, g: int, b: int) -> Color:
	return Color(float(r) / 255.0, float(g) / 255.0, float(b) / 255.0)

func _ratio_col(t: float) -> Color:
	t = clampf(t, 0.0, 1.0)
	if t < 0.5:
		return _rgb(235, int(60 + 170 * (t * 2.0)), 55)
	return _rgb(int(235 - 180 * ((t - 0.5) * 2.0)), 230, int(55 + 75 * ((t - 0.5) * 2.0)))

func _capture_vis_snapshot(id: String, frame_idx: int, label: String, tick_num: int) -> Dictionary:
	PhysicsServer3D.space_set_active(_space, false)
	_sync_visuals()
	await process_frame
	await process_frame
	var img := root.get_texture().get_image()
	var fname := "%s_f%d.png" % [id, frame_idx]
	var png_path := _out_dir.path_join(fname)
	img.save_png(png_path)
	if frame_idx == 2:
		img.save_png(_out_dir.path_join("%s.png" % [id]))
	var bodies_snap := {}
	for v in _vis_sync:
		var xf: Transform3D = PhysicsServer3D.body_get_state(v.body, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var vel: Vector3 = PhysicsServer3D.body_get_state(v.body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		bodies_snap[v.name] = {
			"pos": [snappedf(xf.origin.x, 0.0001), snappedf(xf.origin.y, 0.0001), snappedf(xf.origin.z, 0.0001)],
			"vel": [snappedf(vel.x, 0.001), snappedf(vel.y, 0.001), snappedf(vel.z, 0.001)],
		}
	PhysicsServer3D.space_set_active(_space, true)
	return {
		"idx": frame_idx,
		"label": label,
		"ticks": tick_num,
		"freeze_sec": snappedf(float(tick_num) * DT, 0.01),
		"png": fname,
		"bodies": bodies_snap,
	}

func _simulate_and_capture(id: String, title: String, ticks_spec, gravity: float, cam_pos: Vector3, cam_target: Vector3, hook_fn: Callable = Callable()) -> void:
	var targets: Array = ticks_spec if typeof(ticks_spec) == TYPE_ARRAY else [int(ticks_spec)]
	var labels := ["초기 진전", "중반 경과", "안정화 후"]
	var max_tick: int = int(targets[targets.size() - 1])
	var next_cap := 0
	var frames: Array = []
	for t in range(max_tick):
		if hook_fn.is_valid():
			hook_fn.call(t)
		_step_lvs(gravity)
		await physics_frame
		var cur_tick := t + 1
		while next_cap < targets.size() and cur_tick == int(targets[next_cap]):
			var lbl: String = labels[next_cap] if next_cap < labels.size() else ("F%d" % [next_cap + 1])
			var fdict: Dictionary = await _capture_vis_snapshot(id, next_cap + 1, lbl, cur_tick)
			frames.append(fdict)
			next_cap += 1
	var primary: Dictionary = frames[1] if frames.size() >= 2 else frames[0]
	_telemetry[id] = {
		"title": title,
		"ticks": primary.ticks,
		"freeze_sec": primary.freeze_sec,
		"cam_pos": [cam_pos.x, cam_pos.y, cam_pos.z],
		"cam_target": [cam_target.x, cam_target.y, cam_target.z],
		"bodies": primary.bodies,
		"frames": frames,
	}
	print("[CMP][%s] Captured %s (%s) @ %s -> %d frames (%d tracked)" % [_tag, id, title, str(targets), frames.size(), primary.bodies.size()])

func _want(id: String) -> bool:
	return _filter_set.is_empty() or _filter_set.has(id)

func _run_basic_demo_comparison(id: String, demo_id: int, title: String, ticks_list: Array, cam_pos: Vector3, cam_target: Vector3) -> void:
	_clear_scene()
	_scene_node = Node3D.new()
	_root_node.add_child(_scene_node)
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)
	PhysicsServer3D.area_set_param(_space, PhysicsServer3D.AREA_PARAM_GRAVITY, 10.0)
	PhysicsServer3D.area_set_param(_space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0, -1, 0))
	PhysicsServer3D.area_set_param(_space, PhysicsServer3D.AREA_PARAM_LINEAR_DAMP, 0.0)
	PhysicsServer3D.area_set_param(_space, PhysicsServer3D.AREA_PARAM_ANGULAR_DAMP, 0.0)
	_rids.append(_space)
	_cam.look_at_from_position(cam_pos, cam_target, Vector3.UP)

	var builder = DemoBuilderScript.new()
	builder.build_demo(demo_id, _scene_node, _space)
	var labels := ["초기 진전", "중반 경과", "안정화 후"]
	var max_tick: int = int(ticks_list[ticks_list.size() - 1])
	var next_cap := 0
	var frames: Array = []
	for t in range(max_tick):
		builder.step_demo_logic(t, _scene_node)
		await physics_frame
		var cur_tick := t + 1
		while next_cap < ticks_list.size() and cur_tick == int(ticks_list[next_cap]):
			PhysicsServer3D.space_set_active(_space, false)
			builder.sync_transforms()
			await process_frame
			await process_frame
			var f_idx := next_cap + 1
			var img := root.get_texture().get_image()
			var fname := "%s_f%d.png" % [id, f_idx]
			img.save_png(_out_dir.path_join(fname))
			if f_idx == 2:
				img.save_png(_out_dir.path_join("%s.png" % [id]))
			var bodies_snap := {}
			var dyn_idx := 0
			for bi in range(builder.body_rids.size()):
				if builder.body_dynamic[bi] != 0:
					var b_rid: RID = builder.body_rids[bi]
					var xf: Transform3D = PhysicsServer3D.body_get_state(b_rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
					var vel: Vector3 = PhysicsServer3D.body_get_state(b_rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
					bodies_snap["Body_%02d" % [dyn_idx]] = {
						"pos": [snappedf(xf.origin.x, 0.0001), snappedf(xf.origin.y, 0.0001), snappedf(xf.origin.z, 0.0001)],
						"vel": [snappedf(vel.x, 0.001), snappedf(vel.y, 0.001), snappedf(vel.z, 0.001)],
					}
					dyn_idx += 1
			frames.append({
				"idx": f_idx,
				"label": labels[next_cap] if next_cap < labels.size() else ("F%d" % [f_idx]),
				"ticks": cur_tick,
				"freeze_sec": snappedf(float(cur_tick) * DT, 0.01),
				"png": fname,
				"bodies": bodies_snap,
			})
			PhysicsServer3D.space_set_active(_space, true)
			next_cap += 1

	var primary: Dictionary = frames[1] if frames.size() >= 2 else frames[0]
	_telemetry[id] = {
		"title": title,
		"source_tc": demo_id,
		"track": "basic",
		"ticks": primary.ticks,
		"freeze_sec": primary.freeze_sec,
		"cam_pos": [cam_pos.x, cam_pos.y, cam_pos.z],
		"cam_target": [cam_target.x, cam_target.y, cam_target.z],
		"bodies": primary.bodies,
		"frames": frames,
	}
	print("[CMP][%s] Captured %s (#%02d %s) @ %s -> %d frames (%d dynamic bodies)" % [_tag, id, demo_id, title, str(ticks_list), frames.size(), primary.bodies.size()])
	builder.cleanup(_scene_node)

func _run_all() -> void:
	# CMP01: TC01_MaxForce_LiftSweep (1.05s = 63t)
	if _want("CMP01"):
		var cp := Vector3(0, 7.6, -12.5); var ct := Vector3(0, 5.8, 2.5)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.9), Vector3(18.0, 0.10, 0.10), _rgb(255, 220, 60), "START Y=6m")
		_add_ref_bar(Vector3(0, 8.0, 3.9), Vector3(18.0, 0.10, 0.10), _rgb(60, 240, 140), "1s TARGET Y=8m")
		_add_ref_bar(Vector3(0, 3.0, 3.9), Vector3(18.0, 0.10, 0.10), _rgb(240, 80, 80), "DROP Y=3m")
		var specs := [
			["MF=0", 0.0, true, _rgb(210, 50, 50)],
			["0.25W", 0.25 * G_DEFAULT, true, _rgb(235, 95, 50)],
			["0.50W", 0.50 * G_DEFAULT, true, _rgb(245, 145, 50)],
			["Def 0.91W", 8.9, true, _rgb(245, 210, 60)],
			["1.05W", 1.05 * G_DEFAULT, true, _rgb(165, 225, 70)],
			["1.50W", 1.50 * G_DEFAULT, true, _rgb(85, 225, 110)],
			["2.00W", 2.00 * G_DEFAULT, true, _rgb(45, 210, 165)],
			["Unl", 0.1, false, _rgb(60, 180, 255)],
		]
		for i in range(specs.size()):
			var x := -7.0 + i * 2.0
			var b := _spawn_box("Lift_%d" % [i + 1], Vector3(x, 6.0, 2.5), Vector3(1.0, 1.0, 1.0), 1.0, specs[i][3], 0.3, 0.0, 2, 0, true, specs[i][0])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3(0, 2.0, 0), "mf": specs[i][1], "lim": specs[i][2]})
		await _simulate_and_capture("CMP01", "TC01 MaxForce LiftSweep (8 Lanes)", [30, 63, 96], G_DEFAULT, cp, ct)

	# CMP02: TC02_MaxForce_Default890 (1.00s = 60t)
	if _want("CMP02"):
		var cp := Vector3(0, 6.8, -8.8); var ct := Vector3(0, 5.8, 2.0)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.2), Vector3(10.0, 0.08, 0.08), _rgb(255, 220, 60), "START Y=6m")
		_add_ref_bar(Vector3(0, 8.0, 3.2), Vector3(10.0, 0.08, 0.08), _rgb(70, 240, 140), "TARGET Y=8m")
		var d2 := [[-3.2, "0.50W", 4.9, _rgb(235, 90, 65)], [0.0, "Default 0.91W", 8.9, _rgb(255, 215, 55)], [3.2, "1.10W", 10.78, _rgb(70, 225, 130)]]
		for i in range(d2.size()):
			var b := _spawn_box("Def_%d" % [i + 1], Vector3(d2[i][0], 6.0, 2.0), Vector3(1.0, 1.0, 1.0), 1.0, d2[i][3], 0.3, 0.0, 2, 0, true, d2[i][1])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3(0, 2.0, 0), "mf": d2[i][2], "lim": true})
		await _simulate_and_capture("CMP02", "TC02 Default 890 Threshold", [30, 60, 90], G_DEFAULT, cp, ct)

	# CMP03: TC03_ForceLimits_MassSweep (1.00s = 60t)
	if _want("CMP03"):
		var cp := Vector3(0, 7.8, -11.5); var ct := Vector3(0, 6.0, 2.3)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 5.2), Vector3(16.0, 0.10, 0.10), _rgb(255, 220, 60), "START Y=6m")
		_add_ref_bar(Vector3(0, 8.0, 5.2), Vector3(16.0, 0.10, 0.10), _rgb(60, 240, 140), "TARGET Y=8m")
		var masses := [0.5, 1.0, 2.0, 4.0, 8.0]
		for i in range(masses.size()):
			var x := -5.2 + i * 2.6
			var m: float = masses[i]
			var bl := _spawn_box("LimON_%d" % [i + 1], Vector3(x, 6.0, 1.0), Vector3(1.0, 1.0, 1.0), m, _ratio_col(1.0 - float(i) / 4.0), 0.3, 0.0, 2, 0, true, "Lim %.1fkg" % [m])
			_add_lv({"body": bl.body, "mass": m, "target": Vector3(0, 2.0, 0), "mf": 20.0, "lim": true})
			var bu := _spawn_box("LimOFF_%d" % [i + 1], Vector3(x, 6.0, 3.6), Vector3(1.0, 1.0, 1.0), m, _rgb(60, 180 + int(50 * (1.0 - float(i) / 4.0)), 255), 0.3, 0.0, 2, 0, true, "Unl %.1fkg" % [m])
			_add_lv({"body": bu.body, "mass": m, "target": Vector3(0, 2.0, 0), "mf": 0.1, "lim": false})
		await _simulate_and_capture("CMP03", "TC03 Mass Sweep (LimON vs LimOFF)", [30, 60, 90], G_DEFAULT, cp, ct)

	# CMP04: TC04_ForceLimits_ZeroHover (1.00s = 60t)
	if _want("CMP04"):
		var cp := Vector3(0, 6.4, -9.2); var ct := Vector3(0, 5.0, 2.0)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.2), Vector3(10.0, 0.08, 0.08), _rgb(255, 220, 60), "HOVER Y=6m")
		var d4 := [[-3.2, "LimOFF", false, 0.1, _rgb(65, 210, 255)], [0.0, "LimON 0.5W", true, 4.9, _rgb(240, 120, 60)], [3.2, "LimON 2.0W", true, 19.6, _rgb(80, 225, 120)]]
		for i in range(d4.size()):
			var b := _spawn_box("Hover_%d" % [i + 1], Vector3(d4[i][0], 6.0, 2.0), Vector3(1.0, 1.0, 1.0), 1.0, d4[i][4], 0.3, 0.0, 2, 0, true, d4[i][1])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3.ZERO, "mf": d4[i][3], "lim": d4[i][2]})
		await _simulate_and_capture("CMP04", "TC04 Zero-Velocity Hover", [30, 60, 90], G_DEFAULT, cp, ct)

	# CMP05: TC05_Vector_CombinedForce (0.65s = 39t) — L2 Sag signature!
	if _want("CMP05"):
		var cp := Vector3(0.5, 8.6, -15.0); var ct := Vector3(0.5, 7.2, 2.5)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 8.5, 6.0), Vector3(22.0, 0.10, 0.10), _rgb(255, 220, 60), "START Y=8.5m (Vx=40)")
		_add_ref_bar(Vector3(0, 6.0, 6.0), Vector3(22.0, 0.10, 0.10), _rgb(240, 85, 85), "SAG Y=6.0m")
		var d5 := [
			["0.5W", 0.5 * G_DEFAULT, true, _rgb(230, 65, 65)],
			["1.0W", 1.0 * G_DEFAULT, true, _rgb(245, 145, 55)],
			["2.0W", 2.0 * G_DEFAULT, true, _rgb(240, 220, 65)],
			["5.0W", 5.0 * G_DEFAULT, true, _rgb(80, 225, 125)],
			["Unl", 0.1, false, _rgb(65, 185, 255)],
		]
		for i in range(d5.size()):
			var b := _spawn_box("Comb_%d" % [i + 1], Vector3(-7.0, 8.5, -1.0 + i * 1.8), Vector3(1.0, 1.0, 1.0), 1.0, d5[i][3], 0.3, 0.0, 2, 0, true, d5[i][0])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3(40.0, 0.0, 0.0), "mf": d5[i][1], "lim": d5[i][2]})
		await _simulate_and_capture("CMP05", "TC05 L2 Combined Force Sag", [20, 39, 58], G_DEFAULT, cp, ct)

	# CMP06: TC06_Vector_NoOvershoot (1.00s = 60t)
	if _want("CMP06"):
		var cp := Vector3(0.5, 7.8, -11.5); var ct := Vector3(0.5, 6.8, 2.0)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.4), Vector3(14.0, 0.08, 0.08), _rgb(255, 220, 60), "START Y=6m")
		_add_ref_bar(Vector3(0, 8.0, 3.4), Vector3(14.0, 0.08, 0.08), _rgb(70, 240, 140), "EXACT +2m")
		var d6 := [
			[-4.5, "Up 1.5W", 1.5 * G_DEFAULT, Vector3(0, 2, 0), _rgb(160, 230, 80)],
			[-1.5, "Up 2.0W", 2.0 * G_DEFAULT, Vector3(0, 2, 0), _rgb(70, 230, 130)],
			[ 1.5, "Up 5.0W", 5.0 * G_DEFAULT, Vector3(0, 2, 0), _rgb(60, 210, 210)],
			[ 4.5, "Side 2W", 2.0 * G_DEFAULT, Vector3(2, 0, 0), _rgb(110, 165, 255)],
		]
		for i in range(d6.size()):
			var b := _spawn_box("NoOS_%d" % [i + 1], Vector3(d6[i][0], 6.0, 2.0), Vector3(1.0, 1.0, 1.0), 1.0, d6[i][4], 0.3, 0.0, 2, 0, true, d6[i][1])
			_add_lv({"body": b.body, "mass": 1.0, "target": d6[i][3], "mf": d6[i][2], "lim": true})
		await _simulate_and_capture("CMP06", "TC06 Vector Zero-Overshoot", [30, 60, 90], G_DEFAULT, cp, ct)

	# CMP07: TC07_Mode_Line + TC08_Mode_Plane Combined Showcase (0.95s = 57t)
	if _want("CMP07"):
		var cp := Vector3(0, 11.2, -13.0); var ct := Vector3(0, 4.8, 2.5)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.6), Vector3(16.0, 0.08, 0.08), _rgb(255, 220, 60), "LINE & PLANE START Y=6m")
		_add_ref_bar(Vector3(0, 5.45, 2.5), Vector3(14.0, 0.04, 6.0), _rgb(58, 86, 130), "", 0.35)
		var b_l1 := _spawn_box("Line_Up", Vector3(-6.0, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(80, 230, 130), 0.3, 0.0, 2, 0, true, "Line +Y")
		_add_lv({"body": b_l1.body, "mass": 1.0, "target": Vector3(0, 2.5, 0), "mf": 19.6, "lim": true, "mode": "Line", "axis": Vector3.UP})
		var b_l2 := _spawn_box("Line_X", Vector3(-3.0, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(255, 195, 70), 0.3, 0.0, 2, 0, true, "Line +X (FreeY)")
		_add_lv({"body": b_l2.body, "mass": 1.0, "target": Vector3(2.5, 0, 0), "mf": 19.6, "lim": true, "mode": "Line", "axis": Vector3.RIGHT})
		var b_l3 := _spawn_box("Line_NegDiag", Vector3(0.0, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(240, 110, 80), 0.3, 0.0, 2, 0, true, "Line -Diag")
		_add_lv({"body": b_l3.body, "mass": 1.0, "target": Vector3(-1.768, -1.768, 0), "mf": 29.4, "lim": true, "mode": "Line", "axis": Vector3(0.7071, 0.7071, 0)})
		var b_p1 := _spawn_box("Plane_XZ_2W", Vector3(3.0, 6.0, 0.4), Vector3(1, 1, 1), 1.0, _rgb(255, 165, 75), 0.3, 0.0, 2, 0, true, "Plane(2,1.5)")
		_add_lv({"body": b_p1.body, "mass": 1.0, "target": Vector3(2.0, 0, 1.5), "mf": 19.6, "lim": true, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		var b_p2 := _spawn_box("Plane_Unl", Vector3(6.0, 6.0, 3.6), Vector3(1, 1, 1), 1.0, _rgb(70, 200, 255), 0.3, 0.0, 2, 0, true, "Plane(-2,1.5)Unl")
		_add_lv({"body": b_p2.body, "mass": 1.0, "target": Vector3(-2.0, 0, 1.5), "mf": 0.1, "lim": false, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		await _simulate_and_capture("CMP07", "TC07+TC08 Line & Plane Modes", [28, 57, 86], G_DEFAULT, cp, ct)

	# CMP08: TC09_RelativeTo_Frames (0.95s = 57t)
	if _want("CMP08"):
		var cp := Vector3(0, 7.6, -13.5); var ct := Vector3(0, 6.0, 2.2)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.8), Vector3(18.0, 0.10, 0.10), _rgb(255, 220, 60), "MODES & RELATIVETO Y=6m")
		var p1 := _spawn_box("Vec_World", Vector3(-7.5, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(80, 210, 120), 0.3, 0.0, 2, 0, true, "Vec+World")
		_add_lv({"body": p1.body, "mass": 1.0, "target": Vector3(0, 1.5, 1.5), "mf": 20.0, "lim": true})
		var p2 := _spawn_box("Vec_Att0_45", Vector3(-4.5, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(90, 190, 255), 0.3, 0.0, 2, 0, true, "Att0(45d)")
		_add_lv({"body": p2.body, "mass": 1.0, "target": Vector3(2.0, 0, 0), "mf": 30.0, "lim": true, "rot_local": Basis(Vector3.BACK, deg_to_rad(45.0))})
		var carr := _spawn_box("Att1_Carrier", Vector3(-1.5, 4.8, 2.0), Vector3(1.2, 0.4, 1.2), 1.0, _rgb(160, 120, 255), 0.3, 0.0, 2, 0, true, "Carrier")
		_add_lv({"body": carr.body, "mass": 1.0, "target": Vector3(0, 0, 1.5), "mf": 100.0, "lim": false})
		var p3 := _spawn_box("Vec_Att1", Vector3(-1.5, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(220, 140, 255), 0.3, 0.0, 2, 0, true, "Att1 Follow")
		_add_lv({"body": p3.body, "mass": 1.0, "target": Vector3(0, 1.0, 0), "mf": 30.0, "lim": true, "ref_body": carr.body})
		var p4 := _spawn_box("Line_Up", Vector3(1.5, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(255, 195, 70), 0.3, 0.0, 2, 0, true, "Line Up")
		_add_lv({"body": p4.body, "mass": 1.0, "target": Vector3(0, 2.0, 0), "mf": 20.0, "lim": true, "mode": "Line", "axis": Vector3.UP})
		var p5 := _spawn_box("Plane_XZ", Vector3(4.5, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(255, 130, 90), 0.3, 0.0, 2, 0, true, "Plane XZ")
		_add_lv({"body": p5.body, "mass": 1.0, "target": Vector3(1.5, 0, 1.5), "mf": 20.0, "lim": true, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		var p6 := _spawn_box("ZeroHover", Vector3(7.5, 6.0, 2.0), Vector3(1, 1, 1), 1.0, _rgb(65, 240, 220), 0.3, 0.0, 2, 0, true, "ZeroHover")
		_add_lv({"body": p6.body, "mass": 1.0, "target": Vector3.ZERO, "mf": 0.1, "lim": false})
		await _simulate_and_capture("CMP08", "TC09 RelativeTo Frames & Modes", [28, 57, 86], G_DEFAULT, cp, ct)

	# CMP09: TC10_Gravity_Regimes (Float + Floor Friction Slide, 1.00s = 60t)
	if _want("CMP09"):
		var cp := Vector3(0, 6.2, -11.5); var ct := Vector3(0, 3.2, 2.0)
		_begin_scene(G_DEFAULT, cp, ct, true)
		_add_ref_bar(Vector3(0, 6.0, 3.5), Vector3(14.0, 0.08, 0.08), _rgb(255, 220, 60), "FLOAT START Y=6m")
		var fmfs := [6.0, 10.0, 14.0, 22.0]
		for i in range(4):
			var x := -4.5 + i * 3.0
			var b := _spawn_box("Float_%d" % [i + 1], Vector3(x, 6.0, 2.2), Vector3(1, 1, 1), 1.0, _ratio_col(float(i) / 3.0), 0.3, 0.0, 2, 0, true, "MF=%.0f" % [fmfs[i]])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3(0, 1.8, 0), "mf": fmfs[i], "lim": true})
		var frics := [0.0, 0.3, 0.7, 1.0]
		for i in range(4):
			var x := -4.5 + i * 3.0
			var fr: float = frics[i]
			var b := _spawn_box("Slide_%d" % [i + 1], Vector3(x, 0.51, 0.0), Vector3(1, 1, 1), 1.0, _rgb(255 - int(150 * fr), 150, 90 + int(130 * fr)), fr, 0.0, 1, 1, true, "Fric=%.1f" % [fr])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3(0, 0, 3.5), "mf": 6.0, "lim": true, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		await _simulate_and_capture("CMP09", "TC10 Gravity Float & Friction Slide", [30, 60, 105], G_DEFAULT, cp, ct)

	# CMP10: TC11_Friction_PushLanes (10 Lanes Pusher vs 2kg Obstacle, 1.35s = 81t)
	if _want("CMP10"):
		var cp := Vector3(0, 13.0, -9.5); var ct := Vector3(0, 0.8, 4.2)
		_begin_scene(G_DEFAULT, cp, ct, true)
		_add_ref_bar(Vector3(0, 0.06, 0.0), Vector3(21.0, 0.06, 0.12), _rgb(255, 220, 60), "START Z=0")
		_add_ref_bar(Vector3(0, 0.06, 3.2), Vector3(21.0, 0.06, 0.12), _rgb(255, 110, 80), "OBS Z=3.2m")
		_add_ref_bar(Vector3(0, 0.06, 9.0), Vector3(21.0, 0.06, 0.12), _rgb(70, 240, 140), "GOAL Z=9m")
		var forces := [1.0, 3.0, 5.0, 8.9, 12.0, 18.0, 25.0, 40.0, 80.0, 200.0]
		for i in range(forces.size()):
			var x := -9.0 + i * 2.0
			_spawn_box("Obs_%d" % [i + 1], Vector3(x, 0.51, 3.2), Vector3(1, 1, 1), 2.0, _rgb(140, 145, 160), 0.3, 0.0, 1, 1, true)
			var b := _spawn_box("Push_%d" % [i + 1], Vector3(x, 0.51, 0.0), Vector3(1, 1, 1), 1.0, _ratio_col(float(i) / 9.0), 0.3, 0.0, 1, 1, true, "F=%.0f" % [forces[i]])
			_add_lv({"body": b.body, "mass": 1.0, "target": Vector3(0, 0, 5.0), "mf": forces[i], "lim": true, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		await _simulate_and_capture("CMP10", "TC11 10-Lane Friction Obstacle Push", [40, 81, 135], G_DEFAULT, cp, ct)

	# CMP11: TC12_PartSize_And_Reversal (1.00s = 60t)
	if _want("CMP11"):
		var cp := Vector3(0, 7.6, -12.5); var ct := Vector3(0, 5.8, 2.0)
		_begin_scene(G_DEFAULT, cp, ct, false)
		_add_ref_bar(Vector3(0, 6.0, 3.6), Vector3(15.0, 0.08, 0.08), _rgb(255, 220, 60), "SIZE & REVERSAL Y=6m")
		var ps := _spawn_box("Size50", Vector3(-4.8, 6.0, 2.0), Vector3(0.5, 0.5, 0.5), 0.125, _rgb(80, 235, 135), 0.3, 0.0, 2, 0, true, "0.5m Light")
		var pm := _spawn_box("Size100", Vector3(-1.6, 6.0, 2.0), Vector3(1.0, 1.0, 1.0), 1.0, _rgb(245, 210, 65), 0.3, 0.0, 2, 0, true, "1.0m 1kg")
		var pl := _spawn_box("Size200", Vector3( 1.8, 6.0, 2.0), Vector3(2.0, 2.0, 2.0), 8.0, _rgb(235, 80, 75), 0.3, 0.0, 2, 0, true, "2.0m 8kg")
		var pr := _spawn_box("VelRev", Vector3( 5.2, 6.0, 2.0), Vector3(1.0, 1.0, 1.0), 1.0, _rgb(115, 165, 255), 0.3, 0.0, 2, 0, true, "Rev -6->+2")
		PhysicsServer3D.body_set_state(pr.body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, -6.0, 0))
		_add_lv({"body": ps.body, "mass": 0.125, "target": Vector3(0, 2, 0), "mf": 15.0, "lim": true})
		_add_lv({"body": pm.body, "mass": 1.0, "target": Vector3(0, 2, 0), "mf": 15.0, "lim": true})
		_add_lv({"body": pl.body, "mass": 8.0, "target": Vector3(0, 2, 0), "mf": 15.0, "lim": true})
		_add_lv({"body": pr.body, "mass": 1.0, "target": Vector3(0, 2, 0), "mf": 19.6, "lim": true})
		await _simulate_and_capture("CMP11", "TC12 Part Size & Velocity Reversal", [28, 60, 96], G_DEFAULT, cp, ct)

	# CMP12: TeamProfile_FilteredShapeCast (3-Floor Red/Green/Blue + Ray/Sphere/RotBox/Capsule Sweep Visualization)
	if _want("CMP12"):
		var cp := Vector3(0, 14.5, -18.0); var ct := Vector3(0, 11.5, 0.0)
		_begin_scene(G_DEFAULT, cp, ct, false)
		var fy := [15.0, 11.0, 7.0]
		var masks := [1, 2, 4]
		var cols := [_rgb(235, 65, 65), _rgb(60, 220, 110), _rgb(65, 145, 255)]
		var names := ["RedFloor", "GreenFloor", "BlueFloor"]
		for i in range(3):
			_spawn_box(names[i], Vector3(0, fy[i], 0), Vector3(16.0, 0.36, 6.0), 0.0, cols[i], 0.5, 0.0, masks[i], masks[i], false)
		await physics_frame
		await physics_frame
		var dss := PhysicsServer3D.space_get_direct_state(_space)
		var sph := SphereShape3D.new(); sph.radius = 0.42
		var bx := BoxShape3D.new(); bx.size = Vector3(0.45, 0.85, 0.45)
		var cap := CapsuleShape3D.new(); cap.radius = 0.24; cap.height = 1.2
		var cast_snap := {}
		var group_x := [-5.4, -1.8, 1.8, 5.4]
		var group_lbl := ["Ray", "Sphere", "RotBox", "Capsule"]
		for g in range(4):
			for i in range(3):
				var ox: float = group_x[g] + (i - 1) * 0.95
				var start_p := Vector3(ox, 19.0, 0.0)
				var end_y := 5.0
				if g == 0:
					var hr := dss.intersect_ray(PhysicsRayQueryParameters3D.create(start_p, Vector3(ox, 4.0, 0.0), masks[i]))
					if not hr.is_empty():
						end_y = float(hr.position.y)
				else:
					var pq := PhysicsShapeQueryParameters3D.new()
					pq.transform = Transform3D(Basis.from_euler(Vector3(0.5, 0.25, 0.125)) if g == 2 else Basis.IDENTITY, start_p)
					pq.motion = Vector3(0, -15.0, 0)
					pq.collision_mask = masks[i]
					pq.shape = sph if g == 1 else (bx if g == 2 else cap)
					var rs := dss.cast_motion(pq)
					end_y = 19.0 - 15.0 * rs[0]
				# Draw ray/sweep beam + hit marker mesh
				var beam_len := maxf(19.0 - end_y, 0.05)
				_add_ref_bar(Vector3(ox, end_y + beam_len * 0.5, 0.0), Vector3(0.08, beam_len, 0.08), cols[i], "", 0.95)
				var hm := MeshInstance3D.new()
				if g == 0:
					var bm := BoxMesh.new(); bm.size = Vector3(0.32, 0.32, 0.32); hm.mesh = bm
				elif g == 1:
					var sm := SphereMesh.new(); sm.radius = 0.42; sm.height = 0.84; hm.mesh = sm
				elif g == 2:
					var bm2 := BoxMesh.new(); bm2.size = Vector3(0.45, 0.85, 0.45); hm.mesh = bm2
					hm.basis = Basis.from_euler(Vector3(0.5, 0.25, 0.125))
				else:
					var cm := CapsuleMesh.new(); cm.radius = 0.24; cm.height = 1.2; hm.mesh = cm
				hm.material_override = _make_mat(cols[i].lightened(0.25))
				hm.position = Vector3(ox, end_y, 0.0)
				_scene_node.add_child(hm)
				cast_snap["%s_%s" % [group_lbl[g], ["R", "G", "B"][i]]] = {"pos": [snappedf(ox, 0.01), snappedf(end_y, 0.001), 0.0], "vel": [0, 0, 0]}
			_add_ref_bar(Vector3(group_x[g], 19.6, 0.0), Vector3(2.4, 0.10, 0.10), _rgb(230, 238, 255), group_lbl[g])
		await process_frame
		await process_frame
		var img12 := root.get_texture().get_image()
		img12.save_png(_out_dir.path_join("CMP12.png"))
		_telemetry["CMP12"] = {
			"title": "TeamProfile Filtered ShapeCast (4x3)", "ticks": 2, "freeze_sec": 0.03,
			"cam_pos": [cp.x, cp.y, cp.z], "cam_target": [ct.x, ct.y, ct.z], "bodies": cast_snap,
			"frames": [{"idx": 1, "label": "정적 쿼리", "ticks": 2, "freeze_sec": 0.03, "png": "CMP12.png", "bodies": cast_snap}],
		}
		print("[CMP][%s] Captured CMP12 (TeamProfile Filtered ShapeCast) -> %d queries" % [_tag, cast_snap.size()])

	# CMP13: TC16_CharOnMovingPlatform (Loaded 82kg Capsule vs Empty Lift, 1.05s = 63t)
	if _want("CMP13"):
		var cp := Vector3(0, 3.6, -9.2); var ct := Vector3(0, 2.4, 2.0)
		_begin_scene(G_DEFAULT, cp, ct, true)
		_add_ref_bar(Vector3(0, 1.2, 3.9), Vector3(11.0, 0.08, 0.08), _rgb(255, 220, 60), "START Y=1.2m")
		_add_ref_bar(Vector3(0, 3.0, 3.9), Vector3(11.0, 0.08, 0.08), _rgb(70, 235, 130), "TARGET Y=3.0m")
		var pload := _spawn_box("LoadedLift", Vector3(-2.6, 1.2, 2.0), Vector3(3.4, 0.4, 3.4), 1.0, _rgb(245, 165, 65), 0.7, 0.0, 1, 1, true, "Loaded Lift")
		var pempty := _spawn_box("EmptyLift", Vector3( 2.6, 1.2, 2.0), Vector3(3.4, 0.4, 3.4), 1.0, _rgb(75, 220, 130), 0.7, 0.0, 1, 1, true, "Empty Lift")
		# 82kg human-scale upright capsule riding LoadedLift (with locked rotation via low inertia or upright box-base)
		var rider := _spawn_capsule("Rider82kg", Vector3(-2.6, 2.32, 2.0), 0.35, 1.80, 82.0, _rgb(90, 185, 255), 0.7, true)
		PhysicsServer3D.body_set_axis_lock(rider.body, PhysicsServer3D.BODY_AXIS_ANGULAR_X, true)
		PhysicsServer3D.body_set_axis_lock(rider.body, PhysicsServer3D.BODY_AXIS_ANGULAR_Z, true)
		PhysicsServer3D.body_set_axis_lock(pload.body, PhysicsServer3D.BODY_AXIS_ANGULAR_X, true)
		PhysicsServer3D.body_set_axis_lock(pload.body, PhysicsServer3D.BODY_AXIS_ANGULAR_Z, true)
		PhysicsServer3D.body_set_axis_lock(pempty.body, PhysicsServer3D.BODY_AXIS_ANGULAR_X, true)
		PhysicsServer3D.body_set_axis_lock(pempty.body, PhysicsServer3D.BODY_AXIS_ANGULAR_Z, true)
		_add_lv({"body": pload.body, "mass": 1.0, "target": Vector3(0, 1.8, 0), "mf": 1200.0, "lim": true})
		_add_lv({"body": pempty.body, "mass": 1.0, "target": Vector3(0, 1.8, 0), "mf": 1200.0, "lim": true})
		await _simulate_and_capture("CMP13", "TC16 Loaded vs Empty Lift Platform", [30, 63, 105], G_DEFAULT, cp, ct)

	# CMP14: TC18_Ragdoll_Part_Collision (LV Ram -> Articulated Ragdoll -> 2 Chain Crates, 1.55s = 93t)
	if _want("CMP14"):
		var cp := Vector3(0.4, 3.0, -7.2); var ct := Vector3(0.4, 1.1, 1.8)
		_begin_scene(G_DEFAULT, cp, ct, true)
		_add_ref_bar(Vector3(0, 0.06, 1.8), Vector3(0.08, 0.08, 5.0), _rgb(255, 220, 60), "RAGDOLL X=0")
		_spawn_ragdoll("Rag18", Vector3(0.0, 1.12, 1.8))
		_spawn_box("ChainCrate1", Vector3(1.65, 0.48, 1.8), Vector3(0.95, 0.95, 0.95), 1.0, _rgb(245, 205, 70), 0.3, 0.0, 1, 1, true)
		_spawn_box("ChainCrate2", Vector3(2.90, 0.48, 1.8), Vector3(0.95, 0.95, 0.95), 1.0, _rgb(80, 225, 145), 0.3, 0.0, 1, 1, true)
		var ram := _spawn_box("LV_Ram", Vector3(-2.60, 0.76, 1.8), Vector3(1.5, 1.5, 1.5), 4.0, _rgb(210, 75, 225), 0.15, 0.0, 1, 1, true, "Ram 50k")
		var lv_ram := _add_lv({"body": ram.body, "mass": 4.0, "target": Vector3(4.5, 0, 0), "mf": 500.0, "lim": true, "enabled": false, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		var hook14 := func(t: int) -> void:
			if t == 20:
				lv_ram.enabled = true
		await _simulate_and_capture("CMP14", "TC18 LV Ram -> Ragdoll -> Crates", [45, 93, 150], G_DEFAULT, cp, ct, hook14)

	# CMP15: TC19_TripleComposite_Chain (Exact HV12 fixed camera (0,4.1,-8.8) -> (0,1.33,1.2), 1.35s = 81t)
	if _want("CMP15"):
		var cp := Vector3(0.0, 4.1, -8.8); var ct := Vector3(0.0, 1.33, 1.2)
		_begin_scene(G_DEFAULT, cp, ct, true)
		_add_ref_bar(Vector3(0, 1.6, 3.8), Vector3(13.0, 0.08, 0.08), _rgb(255, 220, 60), "LIFT Y=1.6m")
		_spawn_box("CatchShelf", Vector3(2.4, 0.6, 1.8), Vector3(3.4, 1.2, 2.4), 0.0, _rgb(68, 82, 108), 0.4, 0.0, 1, 1, false)
		var lift := _spawn_box("StrongLift", Vector3(-1.6, 0.6, 1.8), Vector3(3.6, 0.4, 3.6), 4.0, _rgb(75, 220, 130), 0.7, 0.0, 1, 1, true, "Lift")
		PhysicsServer3D.body_set_axis_lock(lift.body, PhysicsServer3D.BODY_AXIS_ANGULAR_X, true)
		PhysicsServer3D.body_set_axis_lock(lift.body, PhysicsServer3D.BODY_AXIS_ANGULAR_Z, true)
		_add_lv({"body": lift.body, "mass": 4.0, "target": Vector3(0, 0.8, 0), "mf": 1400.0, "lim": true})
		_spawn_ragdoll("Rag19", Vector3(-1.6, 1.92, 1.8))
		var ram19 := _spawn_box("ElevatedRam", Vector3(-4.5, 2.55, 1.8), Vector3(1.2, 1.2, 1.2), 4.0, _rgb(210, 75, 225), 0.15, 0.4, 1, 1, true, "Ram")
		var lv_r19 := _add_lv({"body": ram19.body, "mass": 4.0, "target": Vector3.ZERO, "mf": 100.0, "lim": true})
		_spawn_box("ShelfCrate1", Vector3(1.6, 1.72, 1.8), Vector3(1.0, 1.0, 1.0), 1.0, _rgb(245, 205, 70), 0.3, 0.0, 1, 1, true)
		_spawn_box("ShelfCrate2", Vector3(2.9, 1.72, 1.8), Vector3(1.0, 1.0, 1.0), 1.0, _rgb(70, 190, 245), 0.3, 0.0, 1, 1, true)
		_spawn_box("FgObstacle", Vector3(-1.3, 0.52, -0.4), Vector3(1.0, 1.0, 1.0), 2.0, _rgb(140, 145, 160), 0.3, 0.0, 1, 1, true)
		var fgw := _spawn_box("FgWeakPush", Vector3(-3.1, 0.52, -0.4), Vector3(1.0, 1.0, 1.0), 1.0, _rgb(235, 85, 70), 0.3, 0.0, 1, 1, true, "Weak F=3")
		_add_lv({"body": fgw.body, "mass": 1.0, "target": Vector3(3.5, 0, 0), "mf": 3.0, "lim": true, "mode": "Plane", "pu": Vector3.RIGHT, "pv": Vector3.BACK})
		var hook15 := func(t: int) -> void:
			if t == 30:
				lv_r19.mf = 500.0
				lv_r19.target = Vector3(5.0, 0, 0)
		await _simulate_and_capture("CMP15", "TC19 Triple Composite Chain (HV12)", [45, 81, 140], G_DEFAULT, cp, ct, hook15)

	# CMP16..CMP25: Moved from Performance Basic #02..#11 (Restitution, Friction, Slopes, Sliding)
	var basic_specs := [
		{"id": "CMP16", "demo": 2,  "title": "#02 Varying Restitution (5 Spheres)",       "ticks": [65, 115, 195], "cp": Vector3(0, 7.5, 16),  "ct": Vector3(0, 3.0, 0)},
		{"id": "CMP17", "demo": 3,  "title": "#03 Varying Friction on Cubes (40° Ramp)",  "ticks": [70, 115, 210], "cp": Vector3(0, 10, 18),   "ct": Vector3(0, 3.0, 2)},
		{"id": "CMP18", "demo": 4,  "title": "#04 Varying Friction on Slabs (40° Ramp)",  "ticks": [70, 115, 210], "cp": Vector3(0, 10, 18),   "ct": Vector3(0, 3.0, 2)},
		{"id": "CMP19", "demo": 5,  "title": "#05 Varying Friction on Poles (40° Ramp)",  "ticks": [70, 120, 210], "cp": Vector3(0, 12, 20),   "ct": Vector3(0, 4.0, 2)},
		{"id": "CMP20", "demo": 6,  "title": "#06 Friction Test (24 Radial Boxes)",       "ticks": [45, 105, 180], "cp": Vector3(0, 18, 24),   "ct": Vector3(0, 1.0, 0)},
		{"id": "CMP21", "demo": 7,  "title": "#07 Tilted Box Along Tilted Axis",          "ticks": [55, 110, 195], "cp": Vector3(0, 10, 18),   "ct": Vector3(0, 3.0, 0)},
		{"id": "CMP22", "demo": 8,  "title": "#08 Friction on Varying Slopes (7 Pairs)",  "ticks": [50, 110, 190], "cp": Vector3(0, 12, 26),   "ct": Vector3(0, 4.0, 0)},
		{"id": "CMP23", "demo": 9,  "title": "#09 Sliding Box on Inclined Box (10°)",     "ticks": [80, 150, 210], "cp": Vector3(15, 12, -5),  "ct": Vector3(0, 5.5, -10)},
		{"id": "CMP24", "demo": 10, "title": "#10 Sliding Box on Inclined Plane Mesh",    "ticks": [80, 150, 210], "cp": Vector3(15, 12, -5),  "ct": Vector3(0, 5.5, -10)},
		{"id": "CMP25", "demo": 11, "title": "#11 Box Sliding on Wedge on Mesh Plane",    "ticks": [80, 150, 210], "cp": Vector3(15, 12, -5),  "ct": Vector3(0, 5.5, -10)},
		{"id": "CMP26", "demo": 92, "title": "#92 Theo Jansen Strandbeest & Animaris Percipiere", "ticks": [60, 180, 300], "cp": Vector3(5.5, 6.2, 18.5), "ct": Vector3(2.0, 2.0, 0.0)},
	]
	for spec in basic_specs:
		if _want(spec.id):
			await _run_basic_demo_comparison(spec.id, spec.demo, spec.title, spec.ticks, spec.cp, spec.ct)

	var f := FileAccess.open(_out_dir.path_join("telemetry.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(_telemetry, "  "))
	f.close()
	print("[CMP][%s] ALL COMPLETE (%d scenarios) -> %s" % [_tag, _telemetry.size(), _out_dir])
	_clear_scene()
	quit(0)
