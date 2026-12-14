@tool
extends RefCounted

# Havok Animation Tool (HAT) 2015.1 3D Viewport Camera & Display Overlay Controller
# Exact parity with hkOrbitCamera.cs, hkVdbCameraHandler.cs, and 3D Viewport Display menu:
# - LMB Drag: Orbit (-0.005 rad/px)
# - MMB Drag: Pan (0.005)
# - RMB Drag: Dolly/Zoom (0.005)
# - Mouse Wheel: Dolly/Zoom
# - W/S: Forward/Back Dolly | A/D: Pan Left/Right | Q/Z: Pan Up/Down
# - T: Toggle Camera Tracking (Orbit <-> Last Tracking Camera)
# - Y: Zoom Extents Current Character (AABB fit)
# - 6 Camera Modes: Orbit, Tracking, Bone Tracking, Bone Locking, Input Control, Freeze
# - 7 Overlays: DisplayMesh, RenderSkeleton, BoneNames, LocalFrames,
#               DisplayExtractedMotion, WorldFromModelTripod, CharacterBoundingBox

enum CameraMode {
	ORBIT,
	TRACKING,
	BONE_TRACKING,
	BONE_LOCKING,
	INPUT_CONTROL,
	FREEZE,
}

const MODE_NAMES := [
	"Orbit",
	"Tracking",
	"Bone Tracking",
	"Bone Locking",
	"Input Control",
	"Freeze",
]

const OVERLAY_KEYS := [
	["display_mesh", "Display Mesh"],
	["render_skeleton", "Render Skeleton"],
	["bone_names", "Bone Names"],
	["local_frames", "Local Frames"],
	["extracted_motion", "Extracted Motion (Root Trail)"],
	["world_from_model", "World From Model Tripod"],
	["bounding_box", "Character Bounding Box"],
]

var mode: int = CameraMode.TRACKING
var last_tracking_mode: int = CameraMode.TRACKING
var tracked_bone_index: int = 0
var yaw: float = 0.55
var pitch: float = 0.30
var distance: float = 4.25
var pivot: Vector3 = Vector3(0.0, 0.95, 0.0)
var last_actor_pos: Vector3 = Vector3.ZERO
var has_last_actor_pos: bool = false
var bone_lock_offset: Vector3 = Vector3(0.0, 0.3, 2.8)
var user_overriding_play_camera: bool = false

var overlays := {
	"display_mesh": true,
	"render_skeleton": false,
	"bone_names": false,
	"local_frames": false,
	"extracted_motion": false,
	"world_from_model": false,
	"bounding_box": false,
}

var root_trail: PackedVector3Array = PackedVector3Array()
var max_trail_points: int = 360

# Overlay rendering nodes attached to SubViewport (never inside world!)
var _viewport: SubViewport
var _overlay_mesh_node: MeshInstance3D
var _immediate: ImmediateMesh
var _overlay_mat: StandardMaterial3D
var _hud_overlay: Control
var _bone_labels: Array = [] # Array of {pos: Vector2, text: String}

var _dragging_button: int = 0
var _last_mouse_pos: Vector2 = Vector2.ZERO
var _held_cam_keys := {}
var visual_dirty: bool = true
var _cached_mesh_actor: Node = null
var _cached_meshes: Array = []
var _last_display_mesh: bool = true
var _last_cam_pos: Vector3 = Vector3(1e9, 1e9, 1e9)
var _last_cam_pivot: Vector3 = Vector3(1e9, 1e9, 1e9)
var _last_had_3d_overlay: bool = false
var _last_had_hud_labels: bool = false

signal mode_changed(new_mode: int)
signal overlay_changed(key: String, enabled: bool)

func attach_viewport(vp: SubViewport, hud_host: Control):
	_viewport = vp
	_ensure_overlay_nodes()
	if is_instance_valid(_hud_overlay) and _hud_overlay.get_parent() != hud_host:
		if _hud_overlay.get_parent():
			_hud_overlay.get_parent().remove_child(_hud_overlay)
		hud_host.add_child(_hud_overlay)
	elif not is_instance_valid(_hud_overlay):
		_hud_overlay = Control.new()
		_hud_overlay.name = "HatViewportHudOverlay"
		_hud_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_hud_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hud_overlay.draw.connect(_draw_bone_names_hud)
		hud_host.add_child(_hud_overlay)

func _ensure_overlay_nodes():
	if not is_instance_valid(_viewport):
		return
	if not is_instance_valid(_overlay_mesh_node) or _overlay_mesh_node.get_parent() != _viewport:
		_immediate = ImmediateMesh.new()
		_overlay_mat = StandardMaterial3D.new()
		_overlay_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_overlay_mat.vertex_color_use_as_albedo = true
		_overlay_mat.no_depth_test = true
		_overlay_mat.render_priority = 10
		_overlay_mesh_node = MeshInstance3D.new()
		_overlay_mesh_node.name = "HatDebugOverlayMesh"
		_overlay_mesh_node.mesh = _immediate
		_overlay_mesh_node.material_override = _overlay_mat
		_overlay_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_viewport.add_child(_overlay_mesh_node)

func set_mode(new_mode: int):
	if new_mode < 0 or new_mode >= MODE_NAMES.size():
		return
	mode = new_mode
	if mode in [CameraMode.TRACKING, CameraMode.BONE_TRACKING, CameraMode.BONE_LOCKING]:
		last_tracking_mode = mode
	user_overriding_play_camera = (mode != CameraMode.INPUT_CONTROL)
	mode_changed.emit(mode)

func toggle_tracking() -> int:
	# Exact HAT 'T' shortcut: Toggle Camera Tracking between Orbit and last tracking camera
	if mode in [CameraMode.TRACKING, CameraMode.BONE_TRACKING, CameraMode.BONE_LOCKING]:
		set_mode(CameraMode.ORBIT)
	else:
		set_mode(last_tracking_mode)
	return mode

func set_overlay(key: String, enabled: bool):
	if not overlays.has(key):
		return
	overlays[key] = enabled
	if key == "extracted_motion" and not enabled:
		root_trail.clear()
	overlay_changed.emit(key, enabled)

func toggle_overlay(key: String) -> bool:
	if not overlays.has(key):
		return false
	var next := not bool(overlays[key])
	set_overlay(key, next)
	return next

func clear_trail():
	root_trail.clear()
	has_last_actor_pos = false

func reset_camera(actor: Node3D = null, rig: Skeleton3D = null):
	yaw = 0.55
	pitch = 0.30
	distance = 4.25
	pivot = Vector3(0.0, 0.95, 0.0)
	if is_instance_valid(actor):
		zoom_extents_character(actor, rig)

func compute_character_aabb(actor: Node3D, rig: Skeleton3D) -> AABB:
	if is_instance_valid(rig) and rig.get_bone_count() > 0:
		var first := rig.global_transform * rig.get_bone_global_pose(0).origin
		var box := AABB(first, Vector3.ZERO)
		for i in rig.get_bone_count():
			var pt := rig.global_transform * rig.get_bone_global_pose(i).origin
			box = box.expand(pt)
		if box.size.length() > 0.05:
			return box.grow(0.12)
	var base := actor.global_position if is_instance_valid(actor) else Vector3.ZERO
	return AABB(base + Vector3(-0.45, 0.0, -0.45), Vector3(0.9, 1.85, 0.9))

func zoom_extents_character(actor: Node3D, rig: Skeleton3D) -> AABB:
	# Exact HAT 'Y' shortcut: hkVdbCameraHandler.ZoomCharacter -> hkOrbitCamera.ZoomToAabb
	var box := compute_character_aabb(actor, rig)
	pivot = box.get_center()
	var radius := maxf(0.45, box.size.length() * 0.5)
	distance = clampf(radius * 2.55, 1.4, 24.0)
	if is_instance_valid(actor):
		last_actor_pos = actor.global_position
		has_last_actor_pos = true
	return box

func orbit_delta(dx: float, dy: float):
	if mode == CameraMode.FREEZE:
		return
	yaw -= dx * 0.005
	pitch = clampf(pitch + dy * 0.005, -1.42, 1.42)

func pan_delta(dx: float, dy: float):
	if mode == CameraMode.FREEZE:
		return
	var basis := Basis.from_euler(Vector3(-pitch, yaw, 0.0))
	var scale := maxf(0.4, distance * 0.42)
	pivot -= basis.x * (dx * 0.005 * scale)
	pivot += basis.y * (dy * 0.005 * scale)

func dolly_delta(dy: float):
	if mode == CameraMode.FREEZE:
		return
	distance = clampf(distance * exp(dy * 0.005), 0.45, 60.0)

func wheel_dolly(steps: float):
	if mode == CameraMode.FREEZE:
		return
	distance = clampf(distance * pow(0.88, steps), 0.45, 60.0)

func handle_viewport_gui_input(event: InputEvent, is_running_input_control: bool) -> bool:
	# Returns true if the HAT viewport camera consumed this mouse event.
	if mode == CameraMode.FREEZE:
		return false
	if is_running_input_control and mode == CameraMode.INPUT_CONTROL:
		return false
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			wheel_dolly(1.0)
			return true
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			wheel_dolly(-1.0)
			return true
		if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			if event.pressed:
				_dragging_button = event.button_index
				_last_mouse_pos = event.position
				return true
			elif _dragging_button == event.button_index:
				_dragging_button = 0
				return true
	elif event is InputEventMouseMotion and _dragging_button != 0:
		var delta: Vector2 = event.relative
		if delta == Vector2.ZERO:
			delta = event.position - _last_mouse_pos
		_last_mouse_pos = event.position
		if _dragging_button == MOUSE_BUTTON_LEFT:
			orbit_delta(delta.x, delta.y)
			return true
		elif _dragging_button == MOUSE_BUTTON_MIDDLE:
			pan_delta(delta.x, delta.y)
			return true
		elif _dragging_button == MOUSE_BUTTON_RIGHT:
			dolly_delta(delta.y)
			return true
	return false

func handle_key_event(event: InputEventKey, viewport_camera_keys_active: bool) -> bool:
	if not viewport_camera_keys_active or mode == CameraMode.FREEZE:
		_held_cam_keys.clear()
		return false
	if event.ctrl_pressed or event.alt_pressed or event.shift_pressed:
		return false
	var code := event.physical_keycode if event.physical_keycode else event.keycode
	if code in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_Z]:
		if event.pressed:
			_held_cam_keys[code] = true
		else:
			_held_cam_keys.erase(code)
		return true
	return false

func clear_held_keys():
	_held_cam_keys.clear()
	_dragging_button = 0

func step_keyboard_camera(delta: float):
	if _held_cam_keys.is_empty() or mode == CameraMode.FREEZE:
		return
	var step_px := 360.0 * delta
	if _held_cam_keys.has(KEY_W):
		dolly_delta(-step_px)
	if _held_cam_keys.has(KEY_S):
		dolly_delta(step_px)
	if _held_cam_keys.has(KEY_A):
		pan_delta(step_px, 0.0)
	if _held_cam_keys.has(KEY_D):
		pan_delta(-step_px, 0.0)
	if _held_cam_keys.has(KEY_Q):
		pan_delta(0.0, step_px)
	if _held_cam_keys.has(KEY_Z):
		pan_delta(0.0, -step_px)

func active_camera(studio) -> Camera3D:
	if is_instance_valid(studio.world) and studio.world.has_node("FollowCamera"):
		var follow := studio.world.get_node("FollowCamera") as Camera3D
		if is_instance_valid(follow) and (studio.running or follow.current):
			return follow
	if is_instance_valid(studio.camera):
		return studio.camera
	return null

func update_frame(studio, delta: float) -> bool:
	_ensure_overlay_nodes()
	var changed: bool = visual_dirty
	visual_dirty = false
	var actor: Node3D = studio.builder.actor if is_instance_valid(studio.builder.actor) else null
	var rig: Skeleton3D = null
	if is_instance_valid(actor):
		if "skeleton_path" in studio.builder:
			rig = actor.get_node_or_null(studio.builder.skeleton_path) as Skeleton3D

	# Sync DisplayMesh visibility ONLY when actor changed or display_mesh overlay toggled
	if is_instance_valid(actor):
		var want_mesh: bool = bool(overlays.display_mesh)
		if actor != _cached_mesh_actor or want_mesh != _last_display_mesh:
			if actor != _cached_mesh_actor:
				_cached_mesh_actor = actor
				var model := actor.get_node_or_null("Model")
				_cached_meshes = model.find_children("*", "MeshInstance3D", true, false) if is_instance_valid(model) else []
			_last_display_mesh = want_mesh
			for mesh_node in _cached_meshes:
				if is_instance_valid(mesh_node):
					mesh_node.visible = want_mesh
			changed = true

	# Track root motion trail
	if is_instance_valid(actor) and overlays.extracted_motion:
		var pos := actor.global_position
		if root_trail.is_empty() or root_trail[root_trail.size() - 1].distance_to(pos) > 0.03:
			root_trail.append(pos + Vector3(0.0, 0.03, 0.0))
			if root_trail.size() > max_trail_points:
				root_trail = root_trail.slice(root_trail.size() - max_trail_points)
			changed = true

	# Step keyboard camera when active
	var kb_active: bool = (mode != CameraMode.INPUT_CONTROL) or (not studio.running)
	if kb_active and not _held_cam_keys.is_empty() and mode != CameraMode.FREEZE:
		step_keyboard_camera(delta)
		changed = true

	# Apply camera transform unless Input Control is driving FollowCamera during live play
	var cam := active_camera(studio)
	if is_instance_valid(cam):
		var let_actor_drive: bool = bool(studio.running) and mode == CameraMode.INPUT_CONTROL and cam.name == "FollowCamera"
		if not let_actor_drive and mode != CameraMode.FREEZE:
			if is_instance_valid(actor):
				if mode == CameraMode.TRACKING:
					if has_last_actor_pos:
						pivot += actor.global_position - last_actor_pos
					else:
						pivot = actor.global_position + Vector3(0.0, 0.95, 0.0)
					last_actor_pos = actor.global_position
					has_last_actor_pos = true
				elif mode == CameraMode.BONE_TRACKING and is_instance_valid(rig) and rig.get_bone_count() > 0:
					var bi := clampi(tracked_bone_index, 0, rig.get_bone_count() - 1)
					pivot = rig.global_transform * rig.get_bone_global_pose(bi).origin
				elif mode == CameraMode.BONE_LOCKING and is_instance_valid(rig) and rig.get_bone_count() > 0:
					var bi := clampi(tracked_bone_index, 0, rig.get_bone_count() - 1)
					var xf := rig.global_transform * rig.get_bone_global_pose(bi)
					pivot = xf.origin
					var eye := xf.origin + xf.basis * bone_lock_offset
					if not eye.is_equal_approx(_last_cam_pos) or not pivot.is_equal_approx(_last_cam_pivot):
						cam.global_position = eye
						if eye.distance_to(pivot) > 0.01:
							cam.look_at(pivot, Vector3.UP)
						_last_cam_pos = eye
						_last_cam_pivot = pivot
						changed = true
					if _rebuild_debug_geometry(cam, actor, rig):
						changed = true
					return changed
			var offset := Vector3(0.0, sin(pitch), cos(pitch)).rotated(Vector3.UP, yaw) * distance
			var desired_pos := pivot + offset
			if is_instance_valid(actor) and "active_camera_shake" in actor and float(actor.active_camera_shake) > 0.01:
				var amp := float(actor.active_camera_shake) * 0.14
				var ph := float(Time.get_ticks_msec()) * 0.045
				desired_pos += Vector3(sin(ph) * amp, cos(ph * 1.3) * amp * 0.7, sin(ph * 0.8) * amp * 0.5)
				changed = true
			if desired_pos.distance_squared_to(_last_cam_pos) > 0.00001 or pivot.distance_squared_to(_last_cam_pivot) > 0.00001:
				cam.global_position = desired_pos
				if desired_pos.distance_to(pivot) > 0.005:
					cam.look_at(pivot, Vector3.UP)
				_last_cam_pos = desired_pos
				_last_cam_pivot = pivot
				changed = true

	if _rebuild_debug_geometry(cam, actor, rig):
		changed = true
	return changed

func _add_line(a: Vector3, b: Vector3, col: Color):
	_immediate.surface_set_color(col)
	_immediate.surface_add_vertex(a)
	_immediate.surface_set_color(col)
	_immediate.surface_add_vertex(b)

func _add_tripod(origin: Vector3, basis: Basis, axis_len: float):
	_add_line(origin, origin + basis.x.normalized() * axis_len, Color(1.0, 0.25, 0.25))
	_add_line(origin, origin + basis.y.normalized() * axis_len, Color(0.25, 1.0, 0.35))
	_add_line(origin, origin + basis.z.normalized() * axis_len, Color(0.3, 0.65, 1.0))

func _add_aabb(box: AABB, col: Color):
	var p := box.position
	var s := box.size
	var c := [
		p, p + Vector3(s.x, 0, 0), p + Vector3(s.x, 0, s.z), p + Vector3(0, 0, s.z),
		p + Vector3(0, s.y, 0), p + Vector3(s.x, s.y, 0), p + Vector3(s.x, s.y, s.z), p + Vector3(0, s.y, s.z),
	]
	for pair in [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]]:
		_add_line(c[pair[0]], c[pair[1]], col)

func _rebuild_debug_geometry(cam: Camera3D, actor: Node3D, rig: Skeleton3D) -> bool:
	if not is_instance_valid(_immediate):
		return false
	var has_skel := bool(overlays.render_skeleton) and is_instance_valid(rig) and rig.get_bone_count() > 0
	var has_frames := bool(overlays.local_frames) and is_instance_valid(rig) and rig.get_bone_count() > 0
	var has_trail := bool(overlays.extracted_motion) and root_trail.size() >= 2
	var has_tripod := bool(overlays.world_from_model)
	var has_bbox := bool(overlays.bounding_box)
	var has_hand_ik: bool = is_instance_valid(actor) and ("modifier" in actor) and actor.modifier != null and bool(actor.modifier.get("hand_ik_active")) and not actor.modifier.hand_targets.is_empty()
	var has_attach_gizmos: bool = is_instance_valid(actor) and ("attachment_nodes" in actor) and not actor.attachment_nodes.is_empty() and bool(overlays.local_frames or overlays.render_skeleton)
	var has_burst: bool = is_instance_valid(actor) and ("active_particle_burst" in actor) and float(actor.active_particle_burst.get("ttl", 0.0)) > 0.0
	var any_3d: bool = (has_skel or has_frames or has_trail or has_tripod or has_bbox or has_hand_ik or has_attach_gizmos or has_burst) and is_instance_valid(actor)
	var geom_changed := false
	if any_3d:
		_immediate.clear_surfaces()
		_immediate.surface_begin(Mesh.PRIMITIVE_LINES)
		if has_skel:
			var count := rig.get_bone_count()
			for i in count:
				var pos := rig.global_transform * rig.get_bone_global_pose(i).origin
				var parent_idx := rig.get_bone_parent(i)
				if parent_idx >= 0:
					var ppos := rig.global_transform * rig.get_bone_global_pose(parent_idx).origin
					_add_line(ppos, pos, Color("4df3ff"))
				# Joint cross marker
				var r := 0.022
				_add_line(pos - Vector3(r, 0, 0), pos + Vector3(r, 0, 0), Color("fde578"))
				_add_line(pos - Vector3(0, r, 0), pos + Vector3(0, r, 0), Color("fde578"))
				_add_line(pos - Vector3(0, 0, r), pos + Vector3(0, 0, r), Color("fde578"))
		if has_frames:
			var count := rig.get_bone_count()
			var stride := maxi(1, count / 28)
			for i in range(0, count, stride):
				var xf := rig.global_transform * rig.get_bone_global_pose(i)
				_add_tripod(xf.origin, xf.basis, 0.09)
		if has_tripod:
			_add_tripod(actor.global_position + Vector3(0.0, 0.02, 0.0), actor.global_basis, 0.55)
		if has_bbox:
			_add_aabb(compute_character_aabb(actor, rig), Color("4bd7af"))
		if has_trail:
			for i in range(root_trail.size() - 1):
				var t := float(i) / float(maxi(1, root_trail.size() - 1))
				_add_line(root_trail[i], root_trail[i + 1], Color("ff9f43").lerp(Color("fde578"), t))
		if has_hand_ik:
			for hname in actor.modifier.hand_targets:
				var hp: Vector3 = actor.modifier.hand_targets[hname]
				var s := 0.06
				_add_line(hp - Vector3(s, 0, 0), hp + Vector3(s, 0, 0), Color("22d3ee"))
				_add_line(hp - Vector3(0, s, 0), hp + Vector3(0, s, 0), Color("22d3ee"))
				_add_line(hp - Vector3(0, 0, s), hp + Vector3(0, 0, s), Color("22d3ee"))
		if has_attach_gizmos:
			for aid in actor.attachment_nodes:
				var entry = actor.attachment_nodes[aid]
				var anode = entry.get("attach") if entry is Dictionary else entry
				if is_instance_valid(anode) and anode is Node3D:
					_add_tripod(anode.global_position, anode.global_basis, 0.14)
		if has_burst:
			var rad := clampf(1.2 - float(actor.active_particle_burst.get("ttl", 0.0)), 0.2, 1.5) * 1.1
			var cpos := actor.global_position + Vector3(0, 0.06, 0)
			for seg in 16:
				var a0 := float(seg) * TAU / 16.0
				var a1 := float(seg + 1) * TAU / 16.0
				_add_line(cpos + Vector3(cos(a0) * rad, 0, sin(a0) * rad), cpos + Vector3(cos(a1) * rad, 0, sin(a1) * rad), Color("fb923c"))
		_immediate.surface_end()
		_last_had_3d_overlay = true
		geom_changed = true
	elif _last_had_3d_overlay:
		_immediate.clear_surfaces()
		_last_had_3d_overlay = false
		geom_changed = true

	# Project 2D bone names when enabled (skip HUD redraw when bone_names is off and already cleared)
	if overlays.bone_names and is_instance_valid(cam) and is_instance_valid(rig) and is_instance_valid(_hud_overlay):
		_bone_labels.clear()
		var count := rig.get_bone_count()
		var stride := maxi(1, count / 18)
		for i in range(0, count, stride):
			var world_pt := rig.global_transform * rig.get_bone_global_pose(i).origin
			if cam.is_position_behind(world_pt):
				continue
			var pt2 := cam.unproject_position(world_pt)
			if Rect2(Vector2.ZERO, _hud_overlay.size).has_point(pt2):
				_bone_labels.append({"pos": pt2, "text": rig.get_bone_name(i)})
		_last_had_hud_labels = true
		_hud_overlay.queue_redraw()
	elif _last_had_hud_labels:
		_bone_labels.clear()
		_last_had_hud_labels = false
		if is_instance_valid(_hud_overlay):
			_hud_overlay.queue_redraw()
	return geom_changed

func _draw_bone_names_hud():
	if _bone_labels.is_empty():
		return
	var font := ThemeDB.fallback_font
	for item in _bone_labels:
		var pos: Vector2 = item.pos + Vector2(6.0, -4.0)
		var txt: String = item.text
		var sz := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
		_hud_overlay.draw_rect(Rect2(pos - Vector2(3, sz.y), sz + Vector2(6, 4)), Color(0.06, 0.10, 0.16, 0.78))
		_hud_overlay.draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("b9f4ff"))
