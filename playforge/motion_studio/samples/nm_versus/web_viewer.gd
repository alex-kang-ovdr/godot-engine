extends Node3D

# Interactive Godot 4.7.2 WebGL2 / Desktop Character Viewer for Eve & Tachy.
# Supports live EzCloth & hair translucency tuning, 41-clip motion selection/scrubbing,
# 360-degree wind direction/gust/strength control, 16-body NM impulse cheats, orbit camera,
# microsecond profiling telemetry, and bidirectional JavaScriptBridge integration on Web.

const Arena = preload("arena.gd")
const Avatar = preload("avatar.gd")
const Body = preload("full_body.gd")
const SbMotion = preload("sb_motion.gd")
const Turntable = preload("res://addons/paragon_materials/runtime/stage_turntable.gd")

const EZ_KEYS := ["enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "stiffness", "lateral_stiffness", "shear_stiffness", "stretch_limit", "compression_limit", "standard_use_substep", "bend_stiffness", "bend_curvature", "bend_flatness", "bend_max_angle_deg", "bend_use_substep", "stretch_stiffness", "allowed_stretch", "stretch_rigid_factor", "stretch_use_substep", "stitch_stiffness", "allowed_stitch_distance", "stitch_use_substep", "damping", "local_range_scale", "local_range_max_cm", "local_range_stiffness", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "radius_scale", "wind_scale", "use_min_normal_dist", "min_normal_dist", "use_max_normal_dist", "max_normal_dist", "normal_stiffness", "face_clearance_mm", "gravity_scale", "bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift", "side_wisp_scale", "iterations", "substeps", "pin_mode", "fixed_vertex_alpha", "top_pin_band", "particle_mass", "double_sided", "dummy_bone_length", "limit_angle", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep", "teleport_velocity", "reset_after_teleport", "target_framerate", "slow_motion_factor", "use_blend_translation", "min_translation_blend", "max_translation_blend", "simulation_method", "debug_sim_mesh", "debug_bones", "debug_skeleton", "debug_colliders", "bone_mapping"]
const PART_KEYS := ["enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "stiffness", "lateral_stiffness", "shear_stiffness", "stretch_limit", "compression_limit", "standard_use_substep", "bend_stiffness", "bend_curvature", "bend_flatness", "bend_max_angle_deg", "bend_use_substep", "stretch_stiffness", "allowed_stretch", "stretch_rigid_factor", "stretch_use_substep", "stitch_stiffness", "allowed_stitch_distance", "stitch_use_substep", "damping", "local_range_scale", "local_range_max_cm", "local_range_stiffness", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "radius_scale", "use_min_normal_dist", "min_normal_dist", "use_max_normal_dist", "max_normal_dist", "normal_stiffness", "gravity_scale", "wind_scale", "pin_mode", "fixed_vertex_alpha", "top_pin_band", "particle_mass", "double_sided", "dummy_bone_length", "limit_angle", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep", "teleport_velocity", "reset_after_teleport", "target_framerate", "slow_motion_factor", "use_blend_translation", "min_translation_blend", "max_translation_blend", "simulation_method", "tail_anti_clump", "tail_anti_splay", "bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift", "side_wisp_scale"]
const SPRING_CURVE_KEYS := ["standard_curve", "stretch_curve", "bend_curve", "stitch_curve", "local_range_curve"]
const VIEW_KEYS := ["bone_mapping", "debug_bones", "debug_skeleton", "debug_colliders", "debug_sim_mesh", "gravity_scale"]
const ZERO_G_PRESET := {
	"stiffness": 0.58,
	"lateral_stiffness": 0.25,
	"bend_stiffness": 0.14,
	"stretch_stiffness": 0.72,
	"damping": 0.04,
	"local_range_scale": 1.50,
	"local_range_stiffness": 0.10,
	"face_clearance_mm": 1.5,
	"gravity_scale": 0.0,
	"wind_strength": 0.55,
	"iterations": 3,
	"substeps": 2,
}

var arena := Arena.new()
var turntable := Turntable.new()
var motions := SbMotion.new()
var eve := Avatar.new()
var tachy := Avatar.new()
var eve_body := Body.new()
var tachy_body := Body.new()
var eve_sword: Node3D
var tachy_sword: Node3D
var wind_gizmo := Node3D.new()
var wind_streaks: Array[MeshInstance3D] = []

var _camera: Camera3D
var _is_web := false
var _base_url := ""
var _http := HTTPRequest.new()
var _load_queue: Array[Dictionary] = []
var _req_meta: Dictionary = {}
var _loading := false
var _load_msg := "Initializing..."
var _manifest_clips: Dictionary = {}
var _pending_clip_eve := ""
var _pending_clip_tachy := ""

var eve_loaded := false
var tachy_loaded := false
var eve_body_ready := false
var tachy_body_ready := false
const MAX_CHAR_COUNT := 30
var active_char := "eve" # "eve", "tachy", "both"
var character_count := 1
var _extra_actors: Array[Dictionary] = [] # {"av": Avatar, "sword": Node3D, "role": String}
var _last_pose_eve: Dictionary = {}
var _last_pose_tachy: Dictionary = {}

var clip_eve := "eve/Eve_Sword_Beta_Idle"
var clip_tachy := "tachy/P_Eve_Tachy_Idle"
var clip_time_eve := 0.0
var clip_time_tachy := 0.0
var playing := true
var playback_speed := 1.0
var looping := true
var auto_cycle := false
var lock_root := true
var nm_enabled := true
var show_sword := true
var enforce_grip := true
var show_wind_gizmo := true
var force_wind_gizmo := false
var opaque_compare := false
var _eve_pts: Dictionary = {}
var _eve_velocity := Vector3.ZERO
var _tachy_velocity := Vector3.ZERO
var _tachy_pts: Dictionary = {}
var _eve_nm_age := 10.0
var _tachy_nm_age := 10.0
var _eve_nm_awake := false
var _tachy_nm_awake := false
var _clock := 0.0

# Character turntable yaw & position-only vertical jump (no animation clip change).
const JUMP_VEL := 4.2
const JUMP_GRAV := 15.5
var char_yaw_deg := 0.0
var _cur_char_yaw_deg := 0.0
var jump_y := 0.0
var jump_vy := 0.0
var jump_active := false
var _tuning_override: Dictionary = {}
var _shared_controls := {}

# Orbit camera state (yaw=0 looks from +Z toward character face +Z).
var cam_yaw_deg := 14.0
var cam_pitch_deg := 8.0
var cam_dist := 2.45
var cam_target_y := 1.12
var _cur_yaw_deg := 14.0
var _cur_pitch_deg := 8.0
var _cur_dist := 2.45
var _cur_target := Vector3(0.0, 1.12, 0.0)
var _cam_target_override := Vector3.ZERO
var _use_grip_target := false
var auto_orbit := false
var auto_orbit_speed := 18.0
var _dragging_orbit := false
var _dragging_pan := false
var _touches: Dictionary = {}
var _pinch_dist := 0.0
var _pinch_mid := Vector2.ZERO
var _was_pinching := false

# Profiler metrics
var _anim_ms := 0.0
var _nm_ms := 0.0
var _ez_ms := 0.0
var _last_frame_ms := 16.6
var _push_accum := 0.0
var _ready_pushed := false

func _build_katana(blade_col: Color, trim_col: Color, hilt_col: Color, emit_e: float) -> Node3D:
	var root_n := Node3D.new()
	var steel := StandardMaterial3D.new()
	steel.albedo_color = blade_col
	steel.metallic = 0.85
	steel.roughness = 0.28
	steel.emission_enabled = emit_e > 0.0
	steel.emission = blade_col if emit_e > 0.1 else trim_col
	steel.emission_energy_multiplier = emit_e
	var trim := StandardMaterial3D.new()
	trim.albedo_color = trim_col
	trim.metallic = 0.78
	trim.roughness = 0.35
	var cloth := StandardMaterial3D.new()
	cloth.albedo_color = hilt_col
	cloth.roughness = 0.78

	var parts := [
		[Vector3(0.026, 0.25, 0.030), Vector3(0.0, -0.060, 0.0), cloth, 1.0],
		[Vector3(0.032, 0.022, 0.036), Vector3(0.0, -0.194, 0.0), trim, 1.0],
		[Vector3(0.092, 0.016, 0.062), Vector3(0.0, 0.072, 0.0), trim, 0.90],
		[Vector3(0.034, 0.028, 0.018), Vector3(0.0, 0.094, 0.0), trim, 0.92],
		[Vector3(0.038, 0.88, 0.012), Vector3(0.0, 0.548, 0.0), steel, 0.62],
		[Vector3(0.024, 0.11, 0.009), Vector3(0.0, 1.043, 0.0), steel, 0.0],
	]
	for p in parts:
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		var sz: Vector3 = p[0]
		cyl.radial_segments = 8
		cyl.height = sz.y
		cyl.bottom_radius = sz.x * 0.5
		cyl.top_radius = cyl.bottom_radius * float(p[3])
		mi.mesh = cyl
		mi.scale.z = sz.z / sz.x
		mi.material_override = p[2]
		mi.position = p[1]
		root_n.add_child(mi)
	root_n.top_level = true
	return root_n

func _build_wind_gizmo() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("56efda")
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color.a = 0.90

	var shaft := MeshInstance3D.new()
	var sc := CylinderMesh.new()
	sc.top_radius = 0.008
	sc.bottom_radius = 0.008
	sc.height = 0.28
	shaft.mesh = sc
	shaft.material_override = mat
	shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shaft.rotation.x = PI * 0.5
	shaft.position = Vector3(0.0, 0.0, 0.14)
	wind_gizmo.add_child(shaft)

	var cone := MeshInstance3D.new()
	var cc := CylinderMesh.new()
	cc.top_radius = 0.0
	cc.bottom_radius = 0.026
	cc.height = 0.09
	cone.mesh = cc
	cone.material_override = mat
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cone.rotation.x = PI * 0.5
	cone.position = Vector3(0.0, 0.0, 0.32)
	wind_gizmo.add_child(cone)

	for i in 3:
		var smat := StandardMaterial3D.new()
		smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		smat.albedo_color = Color(0.55, 0.96, 1.0, 0.55)
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.006, 0.006, 0.16)
		bar.mesh = bm
		bar.material_override = smat
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bar.position = Vector3((float(i) - 1.0) * 0.055, (1.0 if i == 1 else -0.6) * 0.032, float(i) * 0.08)
		wind_gizmo.add_child(bar)
		wind_streaks.append(bar)

	wind_gizmo.position = Vector3(-0.78, 1.48, 0.22)
	wind_gizmo.visible = false
	add_child(wind_gizmo)

func _ready() -> void:
	_is_web = OS.has_feature("web")
	add_child(arena)
	add_child(turntable)
	add_child(eve_body)
	add_child(tachy_body)
	add_child(eve)
	add_child(tachy)

	eve_sword = _build_katana(Color("c8f4f8"), Color("72e0a8"), Color("18262e"), 0.24)
	tachy_sword = _build_katana(Color("2a3240"), Color("f2a93b"), Color("1d191c"), 0.14)
	add_child(eve_sword)
	add_child(tachy_sword)
	_build_wind_gizmo()

	_camera = get_viewport().get_camera_3d()
	turntable.camera = _camera
	_http.request_completed.connect(_on_http_done)
	if _is_web:
		# Browser fetch() already decompresses Content-Encoding: gzip transparently;
		# leaving accept_gzip=true causes Godot HTTPRequest to double-decompress (res=8).
		_http.accept_gzip = false
	add_child(_http)

	if _is_web:
		_layout_characters()
		var origin_val: Variant = JavaScriptBridge.eval("window.location.origin")
		var search_val: Variant = JavaScriptBridge.eval("window.location.search")
		_base_url = str(origin_val) if origin_val != null else ""
		var q_str: String = str(search_val) if search_val != null else ""
		_loading = true
		_load_msg = "Loading motion manifest..."
		_enqueue_req("manifest", _base_url + "/assets/motions_manifest.json" + q_str, {})
		_enqueue_req("glb", _base_url + "/assets/eve_web.glb" + q_str, {"role": "eve"})
		_enqueue_req("clip", _base_url + "/assets/clips/eve__Eve_Sword_Beta_Idle.json" + q_str, {"key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})
		_pump_queue()
	else:
		if FileAccess.file_exists("res://local/nm/fighter_motions.json"):
			motions.load_file("res://local/nm/fighter_motions.json")
		if eve.load_skin("eve"):
			eve_loaded = true
			if eve.hair:
				eve.hair.apply_preset("Free Flow")
		if tachy.load_skin("tachy"):
			tachy_loaded = true
			if tachy.hair:
				tachy.hair.apply_preset("Free Flow")
		_layout_characters()
		_sample_actors(0.0)
		_setup_bodies_if_needed()
		_loading = false
		_load_msg = "Ready"
		print("WEB_VIEWER_READY clips=", motions.clips.size(), " eve=", eve_loaded, " tachy=", tachy_loaded)

	set_camera_preset("full")
	_apply_camera_immediate()

func _enqueue_req(kind: String, url: String, meta: Dictionary) -> void:
	for item in _load_queue:
		if str(item.url) == url:
			return
	if not _req_meta.is_empty() and str(_req_meta.get("url", "")) == url:
		return
	var entry := {"kind": kind, "url": url}
	for k in meta:
		entry[k] = meta[k]
	_load_queue.append(entry)

func _pump_queue() -> void:
	if not _req_meta.is_empty() or _load_queue.is_empty():
		if _req_meta.is_empty() and _load_queue.is_empty():
			_loading = false
			if not _load_msg.begins_with("ERR"):
				_load_msg = "Ready"
		return
	_loading = true
	_req_meta = _load_queue.pop_front()
	var url: String = str(_req_meta.url)
	match str(_req_meta.kind):
		"manifest": _load_msg = "Loading 41-clip manifest..."
		"glb": _load_msg = "Loading " + str(_req_meta.role).to_upper() + " GLB model..."
		"clip": _load_msg = "Loading clip " + str(_req_meta.key).get_slice("/", 1) + "..."
	var err := _http.request(url)
	if err != OK:
		_load_msg = "ERR HTTP " + str(err) + " " + url
		push_error(_load_msg)
		_req_meta = {}
		_pump_queue()

func _on_http_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var meta := _req_meta
	_req_meta = {}
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
		_load_msg = "ERR HTTP %d (res=%d) %s" % [code, result, str(meta.get("url", ""))]
		push_error(_load_msg)
		_pump_queue()
		return
	var kind: String = str(meta.get("kind", ""))
	if kind == "manifest":
		var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
		if parsed is Dictionary:
			_manifest_clips.clear()
			for item in (parsed as Dictionary).get("clips", []):
				var d: Dictionary = item
				_manifest_clips[str(d.key)] = d
	elif kind == "glb":
		var role: String = str(meta.role)
		var av: Node3D = eve if role == "eve" else tachy
		var ok: bool = av.load_skin_from_buffer(role, body)
		if ok:
			if role == "eve":
				eve_loaded = true
			else:
				tachy_loaded = true
			if av.hair:
				av.hair.apply_preset("Free Flow")
			if opaque_compare:
				av.set_hair_opaque_compare(true)
			if not _tuning_override.is_empty():
				_apply_tuning_dict(_tuning_override, role)
			if av.hair:
				for key in _shared_controls:
					av.hair.set_global_param(key, _shared_controls[key])
			_layout_characters()
			_sample_actors(0.0)
			_setup_bodies_if_needed()
			_sync_extra_actors()
			print("WEB_GLB_LOADED ", role, " bytes=", body.size())
		else:
			_load_msg = "ERR GLB parse failed: " + role
			push_error(_load_msg)
	elif kind == "clip":
		var ckey: String = str(meta.key)
		var crole: String = str(meta.role)
		var ok_c: bool = motions.load_from_json_text(body.get_string_from_utf8(), true)
		if ok_c:
			if crole == "eve" and (_pending_clip_eve == "" or _pending_clip_eve == ckey):
				clip_eve = ckey
				clip_time_eve = 0.0
				_pending_clip_eve = ""
			elif crole == "tachy" and (_pending_clip_tachy == "" or _pending_clip_tachy == ckey):
				clip_tachy = ckey
				clip_time_tachy = 0.0
				_pending_clip_tachy = ""
			_sample_actors(0.0)
			_setup_bodies_if_needed()
	_pump_queue()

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

func _clear_extra_actors() -> void:
	for entry in _extra_actors:
		var av: Node3D = entry.av
		var sw: Node3D = entry.sword
		if is_instance_valid(av):
			av.queue_free()
		if is_instance_valid(sw):
			sw.queue_free()
	_extra_actors.clear()

func _sync_extra_actors() -> void:
	character_count = clampi(character_count, 1, MAX_CHAR_COUNT)
	if active_char == "both" or character_count <= 1:
		if not _extra_actors.is_empty():
			_clear_extra_actors()
		_layout_characters()
		return
	var role := "tachy" if active_char == "tachy" else "eve"
	var src_ok := tachy_loaded if role == "tachy" else eve_loaded
	var src_av: Node3D = tachy if role == "tachy" else eve
	if not src_ok or src_av == null:
		if not _extra_actors.is_empty():
			_clear_extra_actors()
		return
	if not _extra_actors.is_empty() and str(_extra_actors[0].role) != role:
		_clear_extra_actors()
	var need := character_count - 1
	while _extra_actors.size() > need:
		var pop_e: Dictionary = _extra_actors.pop_back()
		if is_instance_valid(pop_e.av):
			pop_e.av.queue_free()
		if is_instance_valid(pop_e.sword):
			pop_e.sword.queue_free()
	var spawned := false
	while _extra_actors.size() < need:
		var clone_av := Avatar.new()
		add_child(clone_av)
		if not clone_av.load_from_template(src_av):
			clone_av.queue_free()
			push_error("Failed to clone avatar template for " + role)
			break
		var clone_sw := _build_katana(Color("c8f4f8"), Color("72e0a8"), Color("18262e"), 0.24) if role == "eve" else _build_katana(Color("2a3240"), Color("f2a93b"), Color("1d191c"), 0.14)
		add_child(clone_sw)
		_extra_actors.append({"av": clone_av, "sword": clone_sw, "role": role})
		spawned = true
	_layout_characters()
	if spawned:
		_sample_actors(0.0)
		for entry in _extra_actors:
			var av: Node3D = entry.av
			if av.hair:
				av.hair.reset_state()

func _apply_actor_transforms() -> void:
	var yr := deg_to_rad(_cur_char_yaw_deg)
	var ex := -0.72 if active_char == "both" else 0.0
	var tx := 0.72 if active_char == "both" else 0.0
	var use_table := active_char != "both" and character_count == 1
	var base_y := Turntable.TOP_Y if use_table else 0.0
	turntable.visible = use_table
	turntable.position = Vector3.ZERO
	turntable.rotation.y = yr
	eve.position = Vector3(ex, base_y + jump_y, 0.0)
	tachy.position = Vector3(tx, base_y + jump_y, 0.0)
	eve.rotation.y = yr
	tachy.rotation.y = yr
	for i in _extra_actors.size():
		var off := _crowd_offset(i + 1)
		var av: Node3D = _extra_actors[i].av
		av.position = Vector3(off.x, base_y + jump_y, off.z)
		av.rotation.y = yr

func _sync_from_turntable() -> void:
	var deg := wrapf(rad_to_deg(turntable.rotation.y), -180.0, 180.0)
	char_yaw_deg = deg
	_cur_char_yaw_deg = deg
	_apply_actor_transforms()

func _layout_characters() -> void:
	var show_e := (active_char == "eve" or active_char == "both") and eve_loaded
	var show_t := (active_char == "tachy" or active_char == "both") and tachy_loaded
	eve.visible = show_e
	tachy.visible = show_t
	eve_sword.visible = show_e and show_sword
	tachy_sword.visible = show_t and show_sword
	for entry in _extra_actors:
		var is_t := str(entry.role) == "tachy"
		var vis := show_t if is_t else show_e
		entry.av.visible = vis
		entry.sword.visible = vis and show_sword
	_apply_actor_transforms()

func _actor_world_pts(av: Node3D, pts: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in pts:
		out[k] = av.to_global(pts[k])
	return out

func _setup_bodies_if_needed() -> void:
	if eve_loaded and not eve_body_ready and not _eve_pts.is_empty():
		eve_body.setup(_actor_world_pts(eve, _eve_pts))
		for pt in eve_body.parts.values():
			pt.freeze = true
		_eve_nm_awake = false
		eve_body_ready = true
	if tachy_loaded and not tachy_body_ready and not _tachy_pts.is_empty():
		tachy_body.setup(_actor_world_pts(tachy, _tachy_pts))
		for pt in tachy_body.parts.values():
			pt.freeze = true
		_tachy_nm_awake = false
		tachy_body_ready = true

# In-place playback removes forward travel from the root transform. The source
# stores displacement per animation frame. Feed it to inertia, never the camera.
func _root_velocity(av: Node3D, key: String, sample: Dictionary, yaw: float, advanced: bool) -> Vector3:
	if not advanced:
		return Vector3.ZERO
	var speed := float(sample.get("rm", 0.0)) * float(motions.clips[key].fps) * playback_speed
	return av.global_basis * (Vector3.BACK.rotated(Vector3.UP, yaw) * speed)

func _sample_actors(dt: float) -> void:
	_eve_velocity = Vector3.ZERO
	_tachy_velocity = Vector3.ZERO
	var t0 := Time.get_ticks_usec()
	if eve_loaded and eve.visible:
		eve.enforce_sword_grip = enforce_grip
		if motions.has_clip(clip_eve):
			var start_e := clip_time_eve
			var dur_e: float = motions.duration(clip_eve)
			var loop_e: bool = looping or motions.is_loop(clip_eve)
			if playing and dt > 0.0:
				clip_time_eve += dt * playback_speed
				if clip_time_eve >= dur_e:
					if auto_cycle:
						_advance_clip("eve")
					elif loop_e:
						clip_time_eve = fposmod(clip_time_eve, maxf(0.033, dur_e))
					else:
						clip_time_eve = dur_e
			var yaw_e := 0.22 if active_char == "both" else 0.0
			var fe := motions.sample(clip_eve, clip_time_eve)
			_last_pose_eve = fe
			_eve_velocity = _root_velocity(eve, clip_eve, fe, yaw_e, clip_time_eve != start_e)
			_eve_pts = eve.apply_animation_pose(fe, 0.0, yaw_e)
			eve_sword.global_transform = eve.weapon_transform()
			eve_sword.visible = show_sword
	if tachy_loaded and tachy.visible:
		tachy.enforce_sword_grip = enforce_grip
		if motions.has_clip(clip_tachy):
			var start_t := clip_time_tachy
			var dur_t: float = motions.duration(clip_tachy)
			var loop_t: bool = looping or motions.is_loop(clip_tachy)
			if playing and dt > 0.0:
				clip_time_tachy += dt * playback_speed
				if clip_time_tachy >= dur_t:
					if auto_cycle:
						_advance_clip("tachy")
					elif loop_t:
						clip_time_tachy = fposmod(clip_time_tachy, maxf(0.033, dur_t))
					else:
						clip_time_tachy = dur_t
			var yaw_t := -0.22 if active_char == "both" else 0.0
			var ft := motions.sample(clip_tachy, clip_time_tachy)
			_last_pose_tachy = ft
			_tachy_velocity = _root_velocity(tachy, clip_tachy, ft, yaw_t, clip_time_tachy != start_t)
			_tachy_pts = tachy.apply_animation_pose(ft, 0.0, yaw_t)
			tachy_sword.global_transform = tachy.weapon_transform()
			tachy_sword.visible = show_sword
	for entry in _extra_actors:
		var av: Node3D = entry.av
		if not av.visible:
			continue
		av.enforce_sword_grip = enforce_grip
		var is_t := str(entry.role) == "tachy"
		var pose := _last_pose_tachy if is_t else _last_pose_eve
		if not pose.is_empty():
			av.apply_animation_pose(pose, 0.0, 0.0)
			(entry.sword as Node3D).global_transform = av.weapon_transform()
			(entry.sword as Node3D).visible = show_sword
	_anim_ms = float(Time.get_ticks_usec() - t0) / 1000.0

func _advance_clip(role: String) -> void:
	var list: PackedStringArray = motions.clip_names(role)
	if list.is_empty():
		return
	var cur := clip_eve if role == "eve" else clip_tachy
	var idx := list.find(cur)
	var next_key := list[(idx + 1) % list.size()]
	if role == "eve":
		clip_eve = next_key
		clip_time_eve = 0.0
	else:
		clip_tachy = next_key
		clip_time_tachy = 0.0

func _physics_process(dt: float) -> void:
	_clock += dt
	_last_frame_ms = dt * 1000.0
	# Smooth character turntable yaw tracking (capped step keeps EzCloth angular inertia stable).
	if dt <= 0.0:
		_cur_char_yaw_deg = char_yaw_deg
	else:
		var yaw_diff := char_yaw_deg - _cur_char_yaw_deg
		var max_step_deg := 720.0 * dt
		var step_deg := yaw_diff * clampf(dt * 24.0, 0.0, 1.0) if absf(yaw_diff) < 35.0 else clampf(yaw_diff, -max_step_deg, max_step_deg)
		_cur_char_yaw_deg += clampf(step_deg, -max_step_deg, max_step_deg)
		if absf(char_yaw_deg - _cur_char_yaw_deg) < 0.05:
			_cur_char_yaw_deg = char_yaw_deg

	# Position-only vertical ballistic jump (does NOT switch or alter animation clip/pose).
	if jump_active and dt > 0.0:
		jump_y += jump_vy * dt
		jump_vy -= JUMP_GRAV * dt
		if jump_y <= 0.0:
			jump_y = 0.0
			jump_vy = 0.0
			jump_active = false

	_apply_actor_transforms()
	_sample_actors(dt)

	var t_nm := Time.get_ticks_usec()
	if eve_loaded and eve.visible and eve_body_ready and not _eve_pts.is_empty():
		if nm_enabled and _eve_nm_awake:
			var ew := _actor_world_pts(eve, _eve_pts)
			eve_body.drive(ew, dt)
			_eve_nm_age += dt
			var nw := 0.72 * (1.0 - smoothstep(0.18, 0.62, _eve_nm_age))
			if nw > 0.001:
				eve.apply_nm_blend(_eve_pts, eve_body.output(), nw)
				eve_sword.global_transform = eve.weapon_transform()
			if _eve_nm_age > 1.2:
				_eve_nm_awake = false
				for pt in eve_body.parts.values():
					pt.freeze = true
	if tachy_loaded and tachy.visible and tachy_body_ready and not _tachy_pts.is_empty():
		if nm_enabled and _tachy_nm_awake:
			var tw := _actor_world_pts(tachy, _tachy_pts)
			tachy_body.drive(tw, dt)
			_tachy_nm_age += dt
			var nw2 := 0.72 * (1.0 - smoothstep(0.18, 0.62, _tachy_nm_age))
			if nw2 > 0.001:
				tachy.apply_nm_blend(_tachy_pts, tachy_body.output(), nw2)
				tachy_sword.global_transform = tachy.weapon_transform()
			if _tachy_nm_age > 1.2:
				_tachy_nm_awake = false
				for pt in tachy_body.parts.values():
					pt.freeze = true
	_nm_ms = float(Time.get_ticks_usec() - t_nm) / 1000.0

	# Ground clearance lift for heels (except KnockDown).
	var lift_list: Array = [[eve, eve_loaded, clip_eve, eve_sword], [tachy, tachy_loaded, clip_tachy, tachy_sword]]
	for entry in _extra_actors:
		lift_list.append([entry.av, true, clip_tachy if str(entry.role) == "tachy" else clip_eve, entry.sword])
	for pair in lift_list:
		var av: Node3D = pair[0]
		if bool(pair[1]) and av.visible and av.rig and av._root_idx >= 0 and not ("KnockDown" in str(pair[2])):
			var lf_y: float = av.rig.get_bone_global_pose(av.bones["LeftFoot"]).origin.y * av.unit
			var rf_y: float = av.rig.get_bone_global_pose(av.bones["RightFoot"]).origin.y * av.unit
			var min_fy: float = minf(lf_y, rf_y)
			var min_allowed: float = av.ankle_height() - 0.015
			if min_fy < min_allowed:
				var rp: Vector3 = av.rig.get_bone_pose_position(av._root_idx)
				av.rig.set_bone_pose_position(av._root_idx, rp + Vector3(0.0, (min_allowed - min_fy) / maxf(0.01, av.unit), 0.0))
				(pair[3] as Node3D).global_transform = av.weapon_transform()

	# EzCloth hair solver tick + microsecond profiling.
	var ez_sum := 0.0
	var ground_y := Turntable.TOP_Y if (active_char != "both" and character_count == 1) else 0.0
	for av in [eve, tachy]:
		if av.visible and av.hair and av.rig and av.bones.has("Head"):
			av.hair.set_ground_plane(ground_y, true)
			var hw: Transform3D = av.rig.global_transform * av.rig.get_bone_global_pose(av.bones.Head)
			av.hair.tick(hw, dt, _eve_velocity if av == eve else _tachy_velocity)
			ez_sum += av.hair.last_solve_ms()
	for entry in _extra_actors:
		var av: Node3D = entry.av
		if av.visible and av.hair and av.rig and av.bones.has("Head"):
			av.hair.set_ground_plane(ground_y, true)
			var hw: Transform3D = av.rig.global_transform * av.rig.get_bone_global_pose(av.bones.Head)
			av.hair.tick(hw, dt, _tachy_velocity if str(entry.role) == "tachy" else _eve_velocity)
			ez_sum += av.hair.last_solve_ms()
	_ez_ms = ez_sum

	_update_wind_gizmo(dt)
	_update_camera(dt)

func _process(dt: float) -> void:
	if not _is_web:
		return
	var raw_cmds: Variant = JavaScriptBridge.eval("window.__gdDrainCmds ? window.__gdDrainCmds() : '[]'")
	if raw_cmds is String and str(raw_cmds) != "[]":
		var arr: Variant = JSON.parse_string(str(raw_cmds))
		if arr is Array:
			for c in arr:
				if c is Dictionary:
					apply_command(c as Dictionary)
	_push_accum += dt
	if _push_accum >= 0.08 or (not _ready_pushed and (eve_loaded or tachy_loaded)):
		_push_accum = 0.0
		_ready_pushed = eve_loaded or tachy_loaded
		var js_arg := JSON.stringify(JSON.stringify(get_telemetry()))
		JavaScriptBridge.eval("window.__gdPushState && window.__gdPushState(" + js_arg + ")")

func _primary_avatar() -> Node3D:
	if active_char == "tachy" and tachy_loaded:
		return tachy
	return eve if eve_loaded else tachy

func _update_wind_gizmo(_dt: float) -> void:
	var av := _primary_avatar()
	var ws: float = float(av.hair.params.wind_strength) if (av and av.hair) else 0.0
	var show_g: bool = show_wind_gizmo and (force_wind_gizmo or ws > 0.35)
	wind_gizmo.visible = show_g
	if not show_g or not av or not av.hair:
		return
	wind_gizmo.position = Vector3(-1.12, 1.32, 0.05) if active_char == "both" else Vector3(-0.58, 1.32, 0.05)
	var dir: Vector3 = (av.hair.params.wind_dir as Vector3).normalized()
	if dir.is_zero_approx():
		dir = Vector3.RIGHT
	var target_pt: Vector3 = wind_gizmo.position + dir
	var up_ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.94 else Vector3.RIGHT
	wind_gizmo.look_at(target_pt, up_ref)
	# Godot look_at points -Z toward target; arrow mesh points +Z, so rotate 180 deg around Y.
	wind_gizmo.rotate_object_local(Vector3.UP, PI)
	var sc: float = clampf(0.55 + ws * 0.22, 0.55, 1.15)
	wind_gizmo.scale = Vector3.ONE * sc
	for i in wind_streaks.size():
		var bar := wind_streaks[i]
		var z_off := fposmod(_clock * (1.0 + ws * 1.1) + float(i) * 0.15, 0.42) - 0.06
		bar.position.z = z_off

func set_camera_preset(preset_name: String) -> void:
	_use_grip_target = false
	match preset_name:
		"face":
			cam_yaw_deg = 12.0; cam_pitch_deg = 4.0; cam_dist = 1.08; cam_target_y = 1.50
		"upper":
			cam_yaw_deg = 14.0; cam_pitch_deg = 7.0; cam_dist = 2.05; cam_target_y = 1.24
		"full":
			cam_yaw_deg = 16.0; cam_pitch_deg = 9.0; cam_dist = 4.25 if active_char != "both" else 4.75; cam_target_y = 0.84
		"side":
			cam_yaw_deg = 84.0; cam_pitch_deg = 7.0; cam_dist = 2.65; cam_target_y = 1.08
		"back":
			cam_yaw_deg = 176.0; cam_pitch_deg = 10.0; cam_dist = 2.55; cam_target_y = 1.16
		"grip":
			var av := _primary_avatar()
			if av and av.rig:
				_cam_target_override = av.weapon_transform().origin
				_use_grip_target = true
			cam_yaw_deg = 32.0; cam_pitch_deg = 12.0; cam_dist = 0.62

func _apply_camera_immediate() -> void:
	_cur_yaw_deg = cam_yaw_deg
	_cur_pitch_deg = cam_pitch_deg
	_cur_dist = cam_dist
	_cur_target = _cam_target_override if _use_grip_target else Vector3(0.0, cam_target_y, 0.0)
	_update_camera(0.0)

func _update_camera(dt: float) -> void:
	if not _camera:
		return
	if auto_orbit and not _dragging_orbit:
		cam_yaw_deg = fposmod(cam_yaw_deg + auto_orbit_speed * dt + 180.0, 360.0) - 180.0
	if _use_grip_target:
		var av := _primary_avatar()
		if av and av.rig:
			_cam_target_override = av.weapon_transform().origin
	var goal_target := _cam_target_override if _use_grip_target else Vector3(0.0, cam_target_y, 0.0)
	if not _use_grip_target and jump_y > 0.0001:
		var follow_k := clampf(1.0 - (cam_dist - 1.0) * 0.22, 0.35, 0.88)
		goal_target.y += jump_y * follow_k
	var a := 1.0 if dt <= 0.0 else clampf(dt * 12.0, 0.0, 1.0)
	var ad := 1.0 if dt <= 0.0 else clampf(dt * 18.0, 0.0, 1.0)
	_cur_yaw_deg = rad_to_deg(lerp_angle(deg_to_rad(_cur_yaw_deg), deg_to_rad(cam_yaw_deg), a))
	_cur_pitch_deg = lerpf(_cur_pitch_deg, cam_pitch_deg, a)
	_cur_dist = lerpf(_cur_dist, cam_dist, ad)
	_cur_target = _cur_target.lerp(goal_target, a)
	var yr := deg_to_rad(_cur_yaw_deg)
	var pr := deg_to_rad(_cur_pitch_deg)
	var offset := Vector3(sin(yr) * cos(pr), sin(pr), cos(yr) * cos(pr)) * _cur_dist
	_camera.fov = 30.0
	_camera.position = _cur_target + offset
	_camera.look_at(_cur_target, Vector3.UP)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_touches[st.index] = st.position
			_dragging_orbit = false
			_dragging_pan = false
			if _touches.size() == 2:
				turntable.end_pointer()
				var keys := _touches.keys()
				var p0: Vector2 = _touches[keys[0]]
				var p1: Vector2 = _touches[keys[1]]
				_pinch_dist = p0.distance_to(p1)
				_pinch_mid = (p0 + p1) * 0.5
				_was_pinching = true
			elif _touches.size() == 1 and not _was_pinching and turntable.visible:
				turntable.begin_pointer(st.position)
		else:
			_touches.erase(st.index)
			if _touches.size() < 2:
				_pinch_dist = 0.0
			if _touches.is_empty():
				turntable.end_pointer()
				_was_pinching = false
		return
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_touches[sd.index] = sd.position
		if _touches.size() >= 2:
			turntable.end_pointer()
			var keys := _touches.keys()
			var p0: Vector2 = _touches[keys[0]]
			var p1: Vector2 = _touches[keys[1]]
			var d := p0.distance_to(p1)
			var mid := (p0 + p1) * 0.5
			if _pinch_dist > 8.0 and d > 8.0:
				cam_dist = clampf(cam_dist * clampf(_pinch_dist / d, 0.72, 1.38), 0.35, 20.0)
				var dy := mid.y - _pinch_mid.y
				if absf(dy) > 0.0:
					_use_grip_target = false
					cam_target_y = clampf(cam_target_y + dy * 0.0022 * clampf(cam_dist / 2.0, 0.4, 2.0), 0.20, 1.85)
			_pinch_dist = d
			_pinch_mid = mid
			_was_pinching = true
		elif _touches.size() == 1 and not _was_pinching:
			if turntable.visible and turntable.drag_pointer(sd.position):
				_sync_from_turntable()
				return
			cam_yaw_deg -= sd.relative.x * 0.48
			cam_pitch_deg = clampf(cam_pitch_deg + sd.relative.y * 0.30, -28.0, 68.0)
		return
	elif event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		cam_dist = clampf(cam_dist / clampf(mg.factor, 0.6, 1.6), 0.35, 20.0)
		return
	if not _touches.is_empty() or event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if turntable.visible and turntable.handle_input(event):
		_dragging_orbit = false
		_dragging_pan = false
		_sync_from_turntable()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging_orbit = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging_pan = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			cam_dist = clampf(cam_dist * 0.88, 0.35, 20.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			cam_dist = clampf(cam_dist * 1.14, 0.35, 20.0)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging_orbit:
			cam_yaw_deg -= mm.relative.x * 0.42
			cam_pitch_deg = clampf(cam_pitch_deg + mm.relative.y * 0.28, -28.0, 68.0)
		elif _dragging_pan:
			_use_grip_target = false
			cam_target_y = clampf(cam_target_y + mm.relative.y * 0.004, 0.20, 1.85)

func _target_hairs(target: String) -> Array:
	var out := []
	if (target == "both" or target == "eve") and eve.hair:
		out.append(eve.hair)
	if (target == "both" or target == "tachy") and tachy.hair:
		out.append(tachy.hair)
	for entry in _extra_actors:
		var r := str(entry.role)
		if (target == "both" or target == r) and entry.av.hair:
			out.append(entry.av.hair)
	return out

func _target_avatars(target: String) -> Array:
	var out := []
	if (target == "both" or target == "eve") and eve_loaded:
		out.append(eve)
	if (target == "both" or target == "tachy") and tachy_loaded:
		out.append(tachy)
	for entry in _extra_actors:
		var r := str(entry.role)
		if target == "both" or target == r:
			out.append(entry.av)
	return out

static func _normalize_legacy_cloth_dict(raw: Dictionary) -> Dictionary:
	var out: Dictionary = raw.duplicate()
	if out.has("solve_stitch") and not out.has("stitch_stiffness"):
		out["stitch_stiffness"] = out["solve_stitch"]
		if float(out["solve_stitch"]) > 0.001 and not out.has("enable_stitch"):
			out["enable_stitch"] = true
	if out.has("distance_stiffness") and not out.has("local_range_stiffness"):
		out["local_range_stiffness"] = out["distance_stiffness"]
	if out.has("distance_max_cm") and not out.has("local_range_max_cm"):
		out["local_range_max_cm"] = out["distance_max_cm"]
	if out.has("distance_normal_stiffness") and not out.has("normal_stiffness"):
		out["normal_stiffness"] = out["distance_normal_stiffness"]
	if out.has("distance_min_normal_cm") and not out.has("min_normal_dist"):
		out["min_normal_dist"] = float(out["distance_min_normal_cm"]) / 100.0
	if out.has("distance_max_normal_cm") and not out.has("max_normal_dist"):
		out["max_normal_dist"] = float(out["distance_max_normal_cm"]) / 100.0
	return out

func _apply_tuning_dict(cfg: Dictionary, target: String = "both") -> void:
	var hairs := _target_hairs(target)
	var avs := _target_avatars(target)
	if cfg.has("ez_params") and cfg.ez_params is Dictionary:
		var ep: Dictionary = _normalize_legacy_cloth_dict(cfg.ez_params)
		for k in EZ_KEYS:
			if ep.has(k):
				for h in hairs:
					h.set_global_param(k, ep[k])
	# Older snapshots stored the global range spring on the tail as well.
	# Only an explicit per-tail adjustment in the free-swing viewer opts back in.
	var tail_override := bool(cfg.get("ponytail_range_override", false))
	if not tail_override:
		for h in hairs:
			h.set_part_param("ponytail", "local_range_stiffness", 0.0)
	var cfg_pp: Dictionary = cfg.get("part_params", {}) if (cfg.has("part_params") and cfg.part_params is Dictionary) else {}
	if not cfg_pp.has("necktie"):
		for h in hairs:
			h.set_part_param("necktie", "local_range_stiffness", 0.10)
			h.set_part_param("necktie", "local_range_scale", 1.20)
			h.set_part_param("necktie", "wind_scale", 0.90)
	if not cfg_pp.has("front_flap"):
		for h in hairs:
			h.set_part_param("front_flap", "local_range_stiffness", 0.32)
			h.set_part_param("front_flap", "local_range_scale", 1.00)
			h.set_part_param("front_flap", "wind_scale", 0.55)
	if cfg.has("part_params") and cfg.part_params is Dictionary:
		var pp_all: Dictionary = cfg.part_params
		for pname in pp_all:
			var pcfg_v: Variant = pp_all[pname]
			if not (pcfg_v is Dictionary):
				continue
			var pcfg: Dictionary = pcfg_v
			for h in hairs:
				if pcfg.has("alpha_curve") and pcfg.alpha_curve is Dictionary:
					h.set_part_alpha_curve(str(pname), pcfg.alpha_curve)
					if str(pname) == "front_bang" and eve_loaded and h == eve.hair:
						eve.set_hair_alpha_curve(pcfg.alpha_curve)
				for ckey in SPRING_CURVE_KEYS:
					if pcfg.has(ckey) and pcfg[ckey] is Dictionary:
						h.set_part_spring_curve(str(pname), ckey, pcfg[ckey])
				if pcfg.has("prop_curves") and pcfg.prop_curves is Dictionary:
					h.set_part_prop_curves(str(pname), pcfg.prop_curves)
				if pcfg.has("root_bones") and pcfg.root_bones is Array:
					h.set_part_root_bones(str(pname), pcfg.root_bones)
				pcfg = _normalize_legacy_cloth_dict(pcfg)
				for pk in PART_KEYS:
					if pname == "ponytail" and pk == "local_range_stiffness" and not tail_override:
						continue
					if pcfg.has(pk):
						h.set_part_param(str(pname), pk, pcfg[pk])
	if cfg.has("selected_part"):
		var sp_name := str(cfg.selected_part)
		for h in hairs:
			h.selected_part = sp_name
	if cfg.has("wind") and cfg.wind is Dictionary:
		var wd: Dictionary = cfg.wind
		if wd.has("show_gizmo"):
			show_wind_gizmo = bool(wd.show_gizmo)
		for h in hairs:
			if wd.has("strength"): h.params["wind_strength"] = clampf(float(wd.strength), 0.0, 3.0)
			if wd.has("gust"): h.params["wind_gust"] = clampf(float(wd.gust), 0.0, 1.5)
			if wd.has("freq"): h.params["wind_freq"] = clampf(float(wd.freq), 0.5, 12.0)
			var az: float = float(wd.get("azimuth_deg", h.params.get("wind_azimuth_deg", 20.0)))
			var el: float = float(wd.get("elevation_deg", h.params.get("wind_elevation_deg", 10.0)))
			h.set_wind_angles(az, el)
	if cfg.has("hair_params") and cfg.hair_params is Dictionary:
		var hp: Dictionary = cfg.hair_params
		for k in ["bangs_opacity", "wisp_opacity", "wisp_softness", "wisp_u_cutoff", "rim_translucency", "core_cutoff", "lash_opacity", "tip_softness", "show_stiff_map"]:
			if hp.has(k):
				for av in avs:
					if k == "show_stiff_map" and av.hair:
						av.hair.set_heatmap(float(hp[k]) > 0.5, "alpha", {})
						av.set_hair_material_param("show_stiff_map", 0.0)
					else:
						av.set_hair_material_param(k, float(hp[k]))
	if cfg.has("opaque_compare"):
		opaque_compare = bool(cfg.opaque_compare)
		for av in avs:
			av.set_hair_opaque_compare(opaque_compare)
	if cfg.has("nm_enabled"):
		nm_enabled = bool(cfg.nm_enabled)
		if not nm_enabled:
			_eve_nm_awake = false; _tachy_nm_awake = false
			for b in [eve_body, tachy_body]:
				for pt in b.parts.values():
					pt.freeze = true
	if cfg.has("show_sword"):
		show_sword = bool(cfg.show_sword)
		_layout_characters()
	if cfg.has("enforce_grip"):
		enforce_grip = bool(cfg.enforce_grip)
	if cfg.has("char_yaw_deg"):
		char_yaw_deg = clampf(float(cfg.char_yaw_deg), -180.0, 180.0)
		_cur_char_yaw_deg = char_yaw_deg
		_apply_actor_transforms()

func apply_command(cmd: Dictionary) -> void:
	var t := str(cmd.get("type", ""))
	match t:
		"set_background":
			arena.set_background(str(cmd.get("value", "arena")))
		"set_character":
			var c := str(cmd.get("value", "eve"))
			if c in ["eve", "tachy", "both"]:
				active_char = c
				if _is_web:
					var sv2: Variant = JavaScriptBridge.eval("window.location.search")
					var q_str2: String = str(sv2) if sv2 != null else ""
					if (c == "tachy" or c == "both") and not tachy_loaded:
						_enqueue_req("glb", _base_url + "/assets/tachy_web.glb" + q_str2, {"role": "tachy"})
						_enqueue_req("clip", _base_url + "/assets/clips/tachy__P_Eve_Tachy_Idle.json" + q_str2, {"key": "tachy/P_Eve_Tachy_Idle", "role": "tachy"})
						_pump_queue()
					if (c == "eve" or c == "both") and not eve_loaded:
						_enqueue_req("glb", _base_url + "/assets/eve_web.glb" + q_str2, {"role": "eve"})
						_pump_queue()
				_layout_characters()
				if active_char == "both" and cam_dist < 3.4:
					cam_dist = 4.0
				_sample_actors(0.0)
				_setup_bodies_if_needed()
				_sync_extra_actors()
		"set_character_count":
			var prev_cnt := character_count
			character_count = clampi(int(cmd.get("count", 1)), 1, MAX_CHAR_COUNT)
			_sync_extra_actors()
			if character_count > 1 and character_count != prev_cnt:
				var target_d := clampf(4.4 + sqrt(float(character_count - 1)) * 2.45, 4.25, 18.0)
				if character_count > prev_cnt:
					cam_dist = maxf(cam_dist, target_d)
				else:
					cam_dist = minf(cam_dist, target_d + 1.0)
				cam_pitch_deg = maxf(cam_pitch_deg, 13.0)
				cam_target_y = 0.88
			elif character_count == 1 and prev_cnt > 1:
				cam_dist = 4.25
				cam_pitch_deg = 9.0
				cam_target_y = 0.84
		"set_motion":
			var key := str(cmd.get("clip_key", ""))
			var crole := str(cmd.get("role", key.get_slice("/", 0)))
			if key == "":
				return
			if motions.has_clip(key):
				if crole == "eve":
					clip_eve = key; clip_time_eve = 0.0
				else:
					clip_tachy = key; clip_time_tachy = 0.0
				_sample_actors(0.0)
			elif _is_web and _manifest_clips.has(key):
				var entry: Dictionary = _manifest_clips[key]
				if crole == "eve": _pending_clip_eve = key
				else: _pending_clip_tachy = key
				_enqueue_req("clip", _base_url + "/assets/" + str(entry.file), {"key": key, "role": crole})
				_pump_queue()
		"set_playback":
			if cmd.has("playing"): playing = bool(cmd.playing)
			if cmd.has("speed"): playback_speed = clampf(float(cmd.speed), 0.05, 2.0)
			if cmd.has("loop"): looping = bool(cmd.loop)
			if cmd.has("auto_cycle"): auto_cycle = bool(cmd.auto_cycle)
			if cmd.has("lock_root"): lock_root = bool(cmd.lock_root)
			if cmd.has("seek"):
				var u := clampf(float(cmd.seek), 0.0, 1.0)
				if active_char in ["eve", "both"] and motions.has_clip(clip_eve):
					clip_time_eve = u * motions.duration(clip_eve)
				if active_char in ["tachy", "both"] and motions.has_clip(clip_tachy):
					clip_time_tachy = u * motions.duration(clip_tachy)
				_sample_actors(0.0)
			if cmd.has("step_frames"):
				playing = false
				var step_dt := float(cmd.step_frames) / 30.0
				if active_char in ["eve", "both"] and motions.has_clip(clip_eve):
					clip_time_eve = clampf(clip_time_eve + step_dt, 0.0, motions.duration(clip_eve))
				if active_char in ["tachy", "both"] and motions.has_clip(clip_tachy):
					clip_time_tachy = clampf(clip_time_tachy + step_dt, 0.0, motions.duration(clip_tachy))
				_sample_actors(0.0)
		"set_ezcloth":
			var target := str(cmd.get("target", "both"))
			var hairs := _target_hairs(target)
			if cmd.has("preset"):
				var pname := str(cmd.preset)
				if pname == "Zero-G":
					for h in hairs:
						for k in ZERO_G_PRESET:
							h.set_global_param(k, ZERO_G_PRESET[k])
				else:
					for h in hairs:
						h.apply_preset(pname)
			if cmd.has("reset_cloth") and bool(cmd.reset_cloth):
				for h in hairs:
					h.reset_state()
			var cmd_ez := _normalize_legacy_cloth_dict(cmd)
			for k in EZ_KEYS:
				if cmd_ez.has(k):
					if target == "both" and k in VIEW_KEYS:
						_shared_controls[k] = cmd_ez[k]
					for h in hairs:
						h.set_global_param(k, cmd_ez[k])
			for ckey in SPRING_CURVE_KEYS:
				if cmd.has(ckey) and cmd[ckey] is Dictionary:
					for h in hairs:
						h.set_part_spring_curve("all", ckey, cmd[ckey])
		"select_cloth_part":
			var part_sel := str(cmd.get("part", "all"))
			var hairs_sel := _target_hairs(str(cmd.get("target", "both")))
			for h in hairs_sel:
				h.selected_part = part_sel
		"set_ezcloth_part":
			var part_p := str(cmd.get("part", "all"))
			var target_p := str(cmd.get("target", "both"))
			if part_p in ["front_bang", "side_hair", "ponytail", "arm_wing", "necktie", "front_flap"] and target_p == "both":
				target_p = "eve"
			elif part_p == "tachy_hair" and target_p == "both":
				target_p = "tachy"
			var hairs_p := _target_hairs(target_p)
			if cmd.has("preset"):
				var pn := str(cmd.preset)
				if pn == "Zero-G":
					for h in hairs_p:
						for k in ZERO_G_PRESET:
							if k not in ["iterations", "substeps"]:
								h.set_part_param(part_p, k, ZERO_G_PRESET[k])
				else:
					for h in hairs_p:
						h.apply_preset_to_part(part_p, pn)
			if cmd.has("reset_part") and bool(cmd.reset_part):
				for h in hairs_p:
					h.reset_part(part_p)
					if part_p in ["all", "front_bang"] and eve_loaded and h == eve.hair:
						eve.set_hair_alpha_curve(h.part_params[0].alpha_curve)
			if cmd.has("alpha_curve") and cmd.alpha_curve is Dictionary:
				var cv: Dictionary = cmd.alpha_curve
				for h in hairs_p:
					h.set_part_alpha_curve(part_p, cv)
					if part_p in ["all", "front_bang"] and eve_loaded and h == eve.hair:
						eve.set_hair_alpha_curve(h.part_params[0].alpha_curve)
			for ckey in SPRING_CURVE_KEYS:
				if cmd.has(ckey) and cmd[ckey] is Dictionary:
					for h in hairs_p:
						h.set_part_spring_curve(part_p, ckey, cmd[ckey])
			if cmd.has("prop_curves") and cmd.prop_curves is Dictionary:
				for h in hairs_p:
					h.set_part_prop_curves(part_p, cmd.prop_curves)
			if cmd.has("root_bones") and cmd.root_bones is Array:
				for h in hairs_p:
					h.set_part_root_bones(part_p, cmd.root_bones)
			var cmd_p := _normalize_legacy_cloth_dict(cmd)
			for k in PART_KEYS:
				if cmd_p.has(k):
					for h in hairs_p:
						h.set_part_param(part_p, k, cmd_p[k])
		"set_wind":
			var target := str(cmd.get("target", "both"))
			var hairs := _target_hairs(target)
			if cmd.has("show_gizmo"): show_wind_gizmo = bool(cmd.show_gizmo)
			if cmd.has("force_gizmo"): force_wind_gizmo = bool(cmd.force_gizmo)
			for h in hairs:
				if cmd.has("strength"): h.params["wind_strength"] = clampf(float(cmd.strength), 0.0, 3.0)
				if cmd.has("gust"): h.params["wind_gust"] = clampf(float(cmd.gust), 0.0, 1.5)
				if cmd.has("freq"): h.params["wind_freq"] = clampf(float(cmd.freq), 0.5, 12.0)
				var az: float = float(cmd.get("azimuth_deg", h.params.get("wind_azimuth_deg", 20.0)))
				var el: float = float(cmd.get("elevation_deg", h.params.get("wind_elevation_deg", 10.0)))
				h.set_wind_angles(az, el)
		"set_hair_mat":
			var target := str(cmd.get("target", "both"))
			var avs := _target_avatars(target)
			if cmd.has("opaque_compare"):
				opaque_compare = bool(cmd.opaque_compare)
				for av in avs:
					av.set_hair_opaque_compare(opaque_compare)
			for k in ["bangs_opacity", "wisp_opacity", "wisp_softness", "wisp_u_cutoff", "rim_translucency", "core_cutoff", "lash_opacity", "tip_softness", "show_stiff_map"]:
				if cmd.has(k):
					for av in avs:
						if k == "show_stiff_map" and av.hair:
							av.hair.set_heatmap(float(cmd[k]) > 0.5, "alpha", {})
							av.set_hair_material_param("show_stiff_map", 0.0)
						else:
							av.set_hair_material_param(k, float(cmd[k]))
		"set_heatmap":
			var target_hm := str(cmd.get("target", "both"))
			var hm_active := bool(cmd.get("active", false))
			var hm_mode := str(cmd.get("mode", "alpha"))
			var hm_curve: Dictionary = cmd.curve if (cmd.has("curve") and cmd.curve is Dictionary) else {}
			var avs_hm := _target_avatars(target_hm)
			for av in avs_hm:
				if av.hair:
					av.hair.set_heatmap(hm_active, hm_mode, hm_curve)
				av.set_hair_material_param("show_stiff_map", 0.0)
		"set_camera":
			if cmd.has("preset"): set_camera_preset(str(cmd.preset))
			if cmd.has("yaw"): cam_yaw_deg = float(cmd.yaw)
			if cmd.has("pitch"): cam_pitch_deg = clampf(float(cmd.pitch), -28.0, 68.0)
			if cmd.has("dist"): cam_dist = clampf(float(cmd.dist), 0.35, 20.0)
			if cmd.has("zoom_factor"): cam_dist = clampf(cam_dist / clampf(float(cmd.zoom_factor), 0.35, 2.8), 0.35, 20.0)
			if cmd.has("orbit_dx"): cam_yaw_deg -= float(cmd.orbit_dx) * 0.45
			if cmd.has("orbit_dy"): cam_pitch_deg = clampf(cam_pitch_deg + float(cmd.orbit_dy) * 0.30, -28.0, 68.0)
			if cmd.has("pan_dy"):
				_use_grip_target = false
				cam_target_y = clampf(cam_target_y + float(cmd.pan_dy) * 0.0022 * clampf(cam_dist / 2.0, 0.4, 2.0), 0.20, 1.85)
			if cmd.has("target_y"): _use_grip_target = false; cam_target_y = clampf(float(cmd.target_y), 0.20, 1.85)
			if cmd.has("auto_orbit"): auto_orbit = bool(cmd.auto_orbit)
			if cmd.has("auto_orbit_speed"): auto_orbit_speed = float(cmd.auto_orbit_speed)
		"set_turntable":
			if cmd.has("reset") and bool(cmd.reset):
				char_yaw_deg = 0.0
			if cmd.has("yaw"):
				char_yaw_deg = clampf(float(cmd.yaw), -180.0, 180.0)
			if cmd.has("immediate") and bool(cmd.immediate):
				_cur_char_yaw_deg = char_yaw_deg
				_apply_actor_transforms()
		"pointer":
			var pos := Vector2(float(cmd.get("x", 0.0)), float(cmd.get("y", 0.0))) * get_viewport().get_visible_rect().size
			match str(cmd.get("phase", "move")):
				"start":
					if turntable.visible:
						turntable.begin_pointer(pos)
				"end":
					turntable.end_pointer()
				_:
					if turntable.visible and turntable.drag_pointer(pos):
						_sync_from_turntable()
					else:
						cam_yaw_deg -= float(cmd.get("dx", 0.0)) * 0.45
						cam_pitch_deg = clampf(cam_pitch_deg + float(cmd.get("dy", 0.0)) * 0.30, -28.0, 68.0)
		"trigger_jump":
			jump_active = true
			jump_vy = clampf(float(cmd.get("velocity", JUMP_VEL)), 1.5, 8.0)
		"apply_tuning_state":
			_shared_controls.clear()
			_tuning_override = cmd.duplicate(true)
			_apply_tuning_dict(_tuning_override, str(cmd.get("target", "both")))
		"reset_tuning":
			_shared_controls.clear()
			_tuning_override.clear()
			opaque_compare = false
			show_wind_gizmo = true
			force_wind_gizmo = false
			nm_enabled = true
			show_sword = true
			enforce_grip = true
			char_yaw_deg = 0.0
			_cur_char_yaw_deg = 0.0
			jump_y = 0.0
			jump_vy = 0.0
			jump_active = false
			_eve_nm_awake = false; _tachy_nm_awake = false
			for b in [eve_body, tachy_body]:
				for pt in b.parts.values():
					pt.freeze = true
			for h in _target_hairs("both"):
				h.apply_preset("Free Flow")
				h.selected_part = "all"
				h.show_stiff_overlay = false
				h.set_global_param("enabled", true)
				h.set_global_param("enable_standard", true)
				h.set_global_param("enable_stretch", true)
				h.set_global_param("enable_bend", true)
				h.set_global_param("enable_local_range", true)
				h.set_global_param("allowed_stretch", 0.04)
				h.params["debug_sim_mesh"] = false
				h.params["debug_bones"] = false
				h.params["debug_skeleton"] = false
				h.params["debug_colliders"] = false
				h.set_global_param("bone_mapping", true)
				h.params["wind_gust"] = 0.45
				h.params["wind_freq"] = 4.2
				h.set_wind_angles(20.0, 10.0)
				h.reset_part("all")
				h.reset_state()
			for av in _target_avatars("both"):
				av.reset_hair_material_defaults()
			_layout_characters()
		"trigger_cheat":
			var action := str(cmd.get("action", ""))
			var str_val := float(cmd.get("strength", 1.0))
			if cmd.has("nm_enabled"):
				nm_enabled = bool(cmd.nm_enabled)
				if not nm_enabled:
					_eve_nm_awake = false; _tachy_nm_awake = false
					for b in [eve_body, tachy_body]:
						for pt in b.parts.values():
							pt.freeze = true
			if cmd.has("show_sword"):
				show_sword = bool(cmd.show_sword)
				_layout_characters()
			if cmd.has("enforce_grip"):
				enforce_grip = bool(cmd.enforce_grip)
			var imp := Vector3.ZERO
			match action:
				"hit_front": imp = Vector3(0.0, 0.15, -1.0)
				"hit_back": imp = Vector3(0.0, 0.15, 1.0)
				"hit_left": imp = Vector3(1.0, 0.12, 0.0)
				"hit_right": imp = Vector3(-1.0, 0.12, 0.0)
				"hit_heavy": imp = Vector3(0.2, 0.28, -1.35); str_val *= 1.55
				"reset_all":
					clip_time_eve = 0.0; clip_time_tachy = 0.0
					_eve_nm_age = 10.0; _tachy_nm_age = 10.0
					_eve_nm_awake = false; _tachy_nm_awake = false
					for b in [eve_body, tachy_body]:
						for pt in b.parts.values():
							pt.freeze = true
					char_yaw_deg = 0.0; _cur_char_yaw_deg = 0.0
					jump_y = 0.0; jump_vy = 0.0; jump_active = false
					_apply_actor_transforms()
					for h in _target_hairs("both"):
						h.reset_state()
					set_camera_preset("full")
			if not imp.is_zero_approx() and nm_enabled:
				if eve.visible and eve_body_ready and not _eve_pts.is_empty():
					eve_body.reset_pose(_actor_world_pts(eve, _eve_pts))
					for pt in eve_body.parts.values():
						pt.freeze = false
					_eve_nm_awake = true
					_eve_nm_age = 0.0
					eve_body.hit(imp, str_val)
				if tachy.visible and tachy_body_ready and not _tachy_pts.is_empty():
					tachy_body.reset_pose(_actor_world_pts(tachy, _tachy_pts))
					for pt in tachy_body.parts.values():
						pt.freeze = false
					_tachy_nm_awake = true
					_tachy_nm_age = 0.0
					tachy_body.hit(imp, str_val)

func get_telemetry() -> Dictionary:
	var av := _primary_avatar()
	var h = av.hair if av else null
	var cur_clip := clip_eve if active_char != "tachy" else clip_tachy
	var cur_t := clip_time_eve if active_char != "tachy" else clip_time_tachy
	var cur_dur := motions.duration(cur_clip) if motions.has_clip(cur_clip) else 1.0
	var ez_out := {}
	if h:
		for k in EZ_KEYS:
			ez_out[k] = h.params.get(k, 0.0)
	var hair_out := {}
	if av:
		for k in av.hair_mat_params:
			hair_out[k] = float(av.hair_mat_params[k])
	var particles := 0; var links := 0; var hbones := 0; var aerrs := 0; var min_gap := 0.0; var peak_mm := 0.0
	var vis_actors: Array = [eve, tachy]
	for entry in _extra_actors:
		vis_actors.append(entry.av)
	for a in vis_actors:
		if a.visible and a.hair:
			particles += a.hair.particle_count()
			links += a.hair.link_count()
			hbones += a.hair.bone_count()
			aerrs += a.hair.audit_errors()
			var g: float = a.hair.min_face_gap()
			if g < 99.0:
				min_gap = g * 1000.0 if min_gap == 0.0 else minf(min_gap, g * 1000.0)
			peak_mm = maxf(peak_mm, a.hair.peak_motion() * 1000.0)
	var loaded := []
	if eve_loaded: loaded.append("eve")
	if tachy_loaded: loaded.append("tachy")
	var all_parts := {}
	if eve_loaded and eve.hair:
		var ep_t: Dictionary = eve.hair.get_parts_telemetry()
		for k in ep_t:
			all_parts[k] = ep_t[k]
	if tachy_loaded and tachy.hair:
		var tp_t: Dictionary = tachy.hair.get_parts_telemetry()
		for k in tp_t:
			all_parts[k] = tp_t[k]
	return {
		"ready": (eve_loaded or tachy_loaded),
		"loading": _loading,
		"load_msg": _load_msg,
		"active_char": active_char,
		"character_count": character_count,
		"active_actor_count": (1 if active_char != "both" else (int(eve_loaded) + int(tachy_loaded))) + _extra_actors.size(),
		"background": arena.current_background,
		"loaded_chars": loaded,
		"clip_eve": clip_eve,
		"clip_tachy": clip_tachy,
		"root_speed": (_tachy_velocity if av == tachy else _eve_velocity).length(),
		"clip_time": snappedf(cur_t, 0.01),
		"clip_duration": snappedf(cur_dur, 0.01),
		"playing": playing,
		"speed": playback_speed,
		"loop": looping,
		"auto_cycle": auto_cycle,
		"fps": Engine.get_frames_per_second(),
		"frame_ms": snappedf(_last_frame_ms, 0.01),
		"ezcloth_ms": snappedf(_ez_ms, 0.01),
		"anim_ms": snappedf(_anim_ms, 0.01),
		"nm_ms": snappedf(_nm_ms, 0.01),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"objects": int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		"mem_static_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / (1024.0 * 1024.0), 0.1),
		"particles": particles,
		"links": links,
		"hair_bones": hbones,
		"min_face_gap_mm": snappedf(min_gap, 0.01),
		"peak_motion_mm": snappedf(peak_mm, 0.1),
		"audit_errors": aerrs,
		"wind_strength": float(h.params.wind_strength) if h else 0.0,
		"wind_azimuth_deg": float(h.params.get("wind_azimuth_deg", 20.0)) if h else 20.0,
		"wind_elevation_deg": float(h.params.get("wind_elevation_deg", 10.0)) if h else 10.0,
		"wind_gust": float(h.params.get("wind_gust", 0.45)) if h else 0.45,
		"wind_freq": float(h.params.get("wind_freq", 4.2)) if h else 4.2,
		"wind_live_mag": snappedf(h.last_wind_vec.length(), 0.01) if h else 0.0,
		"ez_params": ez_out,
		"selected_part": h.selected_part if h else "all",
		"parts_meta": [{"id": "all", "label": "전체"}, {"id": "tachy_hair", "label": "타키"}] if active_char == "tachy" else [{"id": "all", "label": "전체"}, {"id": "front_bang", "label": "앞머리"}, {"id": "side_hair", "label": "옆머리"}, {"id": "ponytail", "label": "포니테일"}, {"id": "arm_wing", "label": "팔 날개"}, {"id": "necktie", "label": "넥타이"}, {"id": "front_flap", "label": "앞 천조각"}],
		"part_params": all_parts,
		"hair_params": hair_out,
		"nm_enabled": nm_enabled,
		"show_sword": show_sword,
		"enforce_grip": enforce_grip,
		"show_sim_mesh": bool(h.params.debug_sim_mesh) if h else false,
		"show_skeleton": bool(h.params.get("debug_skeleton", false)) if h else false,
		"show_colliders": bool(h.params.get("debug_colliders", false)) if h else false,
		"col_particles_disabled": int(h.last_col_particle_stats.get("disabled", 0)) if h else 0,
		"col_particles_active": int(h.last_col_particle_stats.get("active", 0)) if h else 0,
		"col_particles_colliding": int(h.last_col_particle_stats.get("colliding", 0)) if h else 0,
		"show_stiff_map": bool(h.show_stiff_overlay) if h else false,
		"heatmap_mode": (h.heatmap_mode if (h and h.show_stiff_overlay) else ""),
		"opaque_compare": opaque_compare,
		"eyelash_mats": av.eyelash_materials.size() if av else 0,
		"arm_colliders": av.hair.arm_collider_count() if (av and av.hair) else 0,
		"tail_chains": av.hair.ponytail_chain_count() if (av and av.hair) else 0,
		"tie_bones": av.hair.tie_bone_count() if (av and av.hair and av.hair.has_method("tie_bone_count")) else 0,
		"flap_bones": av.hair.flap_bone_count() if (av and av.hair and av.hair.has_method("flap_bone_count")) else 0,
		"bang_chains": av.hair.bang_chain_count() if (av and av.hair and av.hair.has_method("bang_chain_count")) else 0,
		"side_chains": av.hair.side_chain_count() if (av and av.hair and av.hair.has_method("side_chain_count")) else 0,
		"bang_vtx_alpha": av.hair.bang_vtx_alpha_stats() if (av and av.hair and av.hair.has_method("bang_vtx_alpha_stats")) else {},
		"quad_stats": av.hair.quad_quality_stats() if (av and av.hair and av.hair.has_method("quad_quality_stats")) else {},
		"auto_orbit": auto_orbit,
		"char_yaw_deg": snappedf(_cur_char_yaw_deg, 0.1),
		"jump_y": snappedf(jump_y, 0.001),
		"jump_active": jump_active,
		"show_wind_gizmo": show_wind_gizmo,
		"cam_dist": snappedf(cam_dist, 0.01),
		"cam_target_y": snappedf(cam_target_y, 0.01),
		"cam_yaw_deg": snappedf(cam_yaw_deg, 0.1),
		"clips_loaded": motions.clips.size(),
	}
