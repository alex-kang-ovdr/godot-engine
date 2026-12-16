@tool
extends RefCounted

const KawaiiModScript := preload("res://addons/motion_studio/runtime/kawaii_physics_modifier.gd")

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

enum ViewMode {
	TEXTURED,
	XRAY_BONES,
	SKINNING_HEATMAP,
	WIREFRAME,
}

const VIEW_MODE_NAMES := [
	"Textured",
	"X-Ray Bones",
	"Skinning Heatmap",
	"Wireframe",
]

const OVERLAY_KEYS := [
	["display_mesh", "Display Mesh"],
	["render_skeleton", "Render Skeleton"],
	["bone_names", "Bone Names"],
	["local_frames", "Local Frames"],
	["extracted_motion", "Extracted Motion (Root Trail)"],
	["world_from_model", "World From Model Tripod"],
	["bounding_box", "Character Bounding Box"],
	["kawaii_colliders", "KawaiiPhysics Colliders"],
]

# Heat is baked per vertex on the CPU into COLOR.r (see _heat_mesh_for). Reading BONE_INDICES / BONE_WEIGHTS in a
# spatial shader is unreliable for GPU-skinned meshes (the values are not the mesh's bind indices), a uniform array
# caps the bone count and only 4 of 8 influences are visible there.
const SKINNING_HEATMAP_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform int inspect_bone = -1;  // informational; the bake already used it
varying float v_heat;

vec3 heat_ramp(float t) {
	float x = clamp(t, 0.0, 1.0);
	if (x < 0.001) {
		return vec3(0.14, 0.19, 0.28);
	}
	vec3 c0 = vec3(0.12, 0.36, 0.92);
	vec3 c1 = vec3(0.10, 0.85, 0.72);
	vec3 c2 = vec3(0.96, 0.84, 0.16);
	vec3 c3 = vec3(0.96, 0.22, 0.18);
	if (x < 0.33) {
		return mix(c0, c1, x / 0.33);
	} else if (x < 0.66) {
		return mix(c1, c2, (x - 0.33) / 0.33);
	}
	return mix(c2, c3, (x - 0.66) / 0.34);
}

void vertex() {
	v_heat = clamp(COLOR.r, 0.0, 1.0);
}

void fragment() {
	ALBEDO = heat_ramp(v_heat);
}
"""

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
	"kawaii_colliders": false,
}

var view_mode: int = ViewMode.TEXTURED
var inspect_bone_index: int = -1
var _xray_ghost_mat: StandardMaterial3D = null
var _heatmap_mat: ShaderMaterial = null
var _saved_mesh_overrides := {}  # instance_id -> Material
var _saved_meshes := {}  # instance_id -> original Mesh while the heatmap mesh is swapped in
var _applied_view_mode: int = -1
var _applied_inspect_bone: int = -999
var _applied_mesh_actor: Node = null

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
signal view_mode_changed(new_view_mode: int)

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

func set_view_mode(new_mode: int) -> void:
	if new_mode < 0 or new_mode >= VIEW_MODE_NAMES.size():
		return
	if view_mode == new_mode:
		return
	view_mode = new_mode
	visual_dirty = true
	view_mode_changed.emit(view_mode)

func set_inspect_bone(bone_idx: int) -> void:
	inspect_bone_index = bone_idx
	_applied_inspect_bone = -999
	visual_dirty = true

func _ensure_view_mode_materials() -> void:
	if _xray_ghost_mat == null:
		_xray_ghost_mat = StandardMaterial3D.new()
		_xray_ghost_mat.albedo_color = Color(0.45, 0.56, 0.72, 0.28)
		_xray_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_xray_ghost_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_xray_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_xray_ghost_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if _heatmap_mat == null:
		var sh := Shader.new()
		sh.code = SKINNING_HEATMAP_SHADER_CODE
		_heatmap_mat = ShaderMaterial.new()
		_heatmap_mat.shader = sh

func _find_kawaii_modifier(rig: Skeleton3D) -> Node:
	if not is_instance_valid(rig):
		return null
	for child in rig.get_children():
		if child.get_script() == KawaiiModScript or child.has_method("get_debug_chain_info"):
			return child
	return null

func _build_bone_roles_uniform(rig: Skeleton3D) -> PackedFloat32Array:
	var roles := PackedFloat32Array()
	roles.resize(256)
	roles.fill(0.0)
	if not is_instance_valid(rig):
		return roles
	var kmod: Node = _find_kawaii_modifier(rig)
	var debug_info: Dictionary = kmod.call("get_debug_chain_info") if kmod != null else {}
	var anchors: Dictionary = debug_info.get("anchor_bones", {})
	var dynamics: Dictionary = debug_info.get("dynamic_bones", {})
	var count := mini(rig.get_bone_count(), 256)
	for i in count:
		if dynamics.has(i):
			roles[i] = 1.0
		elif anchors.has(i):
			roles[i] = 0.45
		else:
			var bname := rig.get_bone_name(i)
			if bname.begins_with("KP_"):
				roles[i] = 0.45 if bname.ends_with("_00") else 1.0
	return roles

## Per skeleton bone index: 1.0 dynamic (KawaiiPhysics simulated), 0.45 anchor/root, 0.0 animated only.
func _build_bone_roles(rig: Skeleton3D) -> PackedFloat32Array:
	var roles := PackedFloat32Array()
	if not is_instance_valid(rig):
		return roles
	roles.resize(rig.get_bone_count())
	roles.fill(0.0)
	var kmod: Node = _find_kawaii_modifier(rig)
	var debug_info: Dictionary = kmod.call("get_debug_chain_info") if kmod != null else {}
	var anchors: Dictionary = debug_info.get("anchor_bones", {})
	var dynamics: Dictionary = debug_info.get("dynamic_bones", {})
	for i in rig.get_bone_count():
		if dynamics.has(i):
			roles[i] = 1.0
		elif anchors.has(i):
			roles[i] = 0.45
		else:
			var bname := rig.get_bone_name(i)
			if bname.begins_with("KP_"):
				roles[i] = 0.45 if bname.ends_with("_00") else 1.0
	return roles

## Copy of `src` whose vertex COLOR.r holds the heat (sum of the vertex's skin weights times the role of each
## influencing bone, or the weight of `inspect_bone_index` alone). Bones/weights stay, so skinning still works.
func _heat_mesh_for(mi: MeshInstance3D, src: Mesh, rig: Skeleton3D, roles: PackedFloat32Array) -> Mesh:
	if src == null or not (src is ArrayMesh) or not is_instance_valid(rig):
		return null
	# skin bind index -> skeleton bone index
	var bind_bone := PackedInt32Array()
	if mi.skin != null:
		bind_bone.resize(mi.skin.get_bind_count())
		for bi in mi.skin.get_bind_count():
			var b := mi.skin.get_bind_bone(bi)
			if b < 0:
				b = rig.find_bone(mi.skin.get_bind_name(bi))
			bind_bone[bi] = b
	var out := ArrayMesh.new()
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var fmt: int = src.surface_get_format(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones = arrays[Mesh.ARRAY_BONES]
		var weights = arrays[Mesh.ARRAY_WEIGHTS]
		var colors := PackedColorArray()
		colors.resize(verts.size())
		colors.fill(Color(0, 0, 0, 1))
		if bones is PackedInt32Array and weights is PackedFloat32Array and verts.size() > 0:
			var k: int = (bones as PackedInt32Array).size() / verts.size()
			for v in verts.size():
				var heat := 0.0
				for j in k:
					var w: float = weights[v * k + j]
					if w <= 0.0:
						continue
					var bi: int = bones[v * k + j]
					var bone := bind_bone[bi] if bi >= 0 and bi < bind_bone.size() else bi
					if inspect_bone_index >= 0:
						if bone == inspect_bone_index:
							heat += w
					elif bone >= 0 and bone < roles.size():
						heat += w * roles[bone]
				colors[v] = Color(clampf(heat, 0.0, 1.0), 0.0, 0.0, 1.0)
		arrays[Mesh.ARRAY_COLOR] = colors
		var keep: int = fmt & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		for c in 4:
			var shift: int = Mesh.ARRAY_FORMAT_CUSTOM_BASE + c * Mesh.ARRAY_FORMAT_CUSTOM_BITS
			keep |= fmt & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << shift)
		out.add_surface_from_arrays(src.surface_get_primitive_type(s), arrays, [], {}, keep)
	# Unskinned surfaces get heat 0 (the shader would otherwise read the default white COLOR as heat 1).
	return out

func apply_view_mode_to_meshes(actor: Node3D, rig: Skeleton3D) -> bool:
	if not is_instance_valid(actor):
		return false
	if actor != _cached_mesh_actor:
		_restore_saved_mesh_overrides()
		_cached_mesh_actor = actor
		var model := actor.get_node_or_null("Model")
		var search_root: Node = model if is_instance_valid(model) else actor
		_cached_meshes = search_root.find_children("*", "MeshInstance3D", true, false)
	var need_update := (
		_applied_view_mode != view_mode
		or _applied_mesh_actor != actor
		or (view_mode == ViewMode.SKINNING_HEATMAP and _applied_inspect_bone != inspect_bone_index)
	)
	if not need_update:
		return false
	_ensure_view_mode_materials()
	if is_instance_valid(_viewport):
		_viewport.debug_draw = Viewport.DEBUG_DRAW_WIREFRAME if view_mode == ViewMode.WIREFRAME else Viewport.DEBUG_DRAW_DISABLED
	var heat_roles := PackedFloat32Array()
	if view_mode == ViewMode.SKINNING_HEATMAP:
		_heatmap_mat.set_shader_parameter("inspect_bone", inspect_bone_index)
		heat_roles = _build_bone_roles(rig)
	for mesh_node in _cached_meshes:
		if not is_instance_valid(mesh_node) or not (mesh_node is MeshInstance3D):
			continue
		var mi: MeshInstance3D = mesh_node as MeshInstance3D
		var mid := mi.get_instance_id()
		if not _saved_mesh_overrides.has(mid):
			_saved_mesh_overrides[mid] = mi.material_override
		if view_mode == ViewMode.SKINNING_HEATMAP:
			if not _saved_meshes.has(mid):
				_saved_meshes[mid] = mi.mesh
			var heat_mesh := _heat_mesh_for(mi, _saved_meshes[mid], rig, heat_roles)
			if heat_mesh != null:
				mi.mesh = heat_mesh
		elif _saved_meshes.has(mid):
			mi.mesh = _saved_meshes[mid]
			_saved_meshes.erase(mid)
		if view_mode == ViewMode.XRAY_BONES:
			mi.material_override = _xray_ghost_mat
		elif view_mode == ViewMode.SKINNING_HEATMAP:
			mi.material_override = _heatmap_mat
		else:
			mi.material_override = _saved_mesh_overrides.get(mid, null)
	_applied_view_mode = view_mode
	_applied_inspect_bone = inspect_bone_index
	_applied_mesh_actor = actor
	return true

func _restore_saved_mesh_overrides() -> void:
	for mesh_node in _cached_meshes:
		if is_instance_valid(mesh_node) and mesh_node is MeshInstance3D:
			var mi: MeshInstance3D = mesh_node as MeshInstance3D
			var mid := mi.get_instance_id()
			if _saved_mesh_overrides.has(mid):
				mi.material_override = _saved_mesh_overrides[mid]
			if _saved_meshes.has(mid):
				mi.mesh = _saved_meshes[mid]
	_saved_mesh_overrides.clear()
	_saved_meshes.clear()
	_applied_view_mode = -1
	_applied_mesh_actor = null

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

	# Sync DisplayMesh visibility & apply 3D view mode (Textured / X-Ray / Skinning Heatmap / Wireframe)
	if is_instance_valid(actor):
		if apply_view_mode_to_meshes(actor, rig):
			changed = true
		var want_mesh: bool = bool(overlays.display_mesh)
		if want_mesh != _last_display_mesh:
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
					var track_pos := actor.global_position
					if has_last_actor_pos:
						pivot += track_pos - last_actor_pos
					else:
						pivot = track_pos + Vector3(0.0, 0.95, 0.0)
					last_actor_pos = track_pos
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

func _add_circle(center: Vector3, axis_u: Vector3, axis_v: Vector3, radius: float, col: Color, segs: int = 16):
	for s in segs:
		var a0 := float(s) * TAU / float(segs)
		var a1 := float(s + 1) * TAU / float(segs)
		var p0 := center + (axis_u * cos(a0) + axis_v * sin(a0)) * radius
		var p1 := center + (axis_u * cos(a1) + axis_v * sin(a1)) * radius
		_add_line(p0, p1, col)

func _add_diamond(center: Vector3, r: float, col: Color):
	var pts := [
		center + Vector3(r, 0, 0), center - Vector3(r, 0, 0),
		center + Vector3(0, r, 0), center - Vector3(0, r, 0),
		center + Vector3(0, 0, r), center - Vector3(0, 0, r),
	]
	for pair in [[0,2],[2,1],[1,3],[3,0],[0,4],[4,1],[1,5],[5,0],[2,4],[4,3],[3,5],[5,2]]:
		_add_line(pts[pair[0]], pts[pair[1]], col)

func _add_kawaii_collider(skel_global: Transform3D, lim: Dictionary):
	var ltype: String = str(lim.get("type", "Sphere"))
	var world_xf := skel_global * Transform3D(Basis(lim.get("basis", Basis.IDENTITY)), Vector3(lim.get("origin", Vector3.ZERO)))
	var b := world_xf.basis.orthonormalized()
	var c := world_xf.origin
	if ltype == "Sphere":
		var r := float(lim.get("radius", 0.05))
		var col := Color("fb923c") if str(lim.get("limit_type", "Outer")) == "Outer" else Color("a855f7")
		_add_circle(c, b.x, b.y, r, col, 16)
		_add_circle(c, b.y, b.z, r, col, 16)
		_add_circle(c, b.z, b.x, r, col, 16)
	elif ltype == "Capsule":
		var r := float(lim.get("radius", 0.05))
		var half_l := float(lim.get("length", 0.10)) * 0.5
		var top := c + b.y * half_l
		var bot := c - b.y * half_l
		var col := Color("38bdf8")
		_add_circle(top, b.x, b.z, r, col, 14)
		_add_circle(bot, b.x, b.z, r, col, 14)
		_add_line(top + b.x * r, bot + b.x * r, col)
		_add_line(top - b.x * r, bot - b.x * r, col)
		_add_line(top + b.z * r, bot + b.z * r, col)
		_add_line(top - b.z * r, bot - b.z * r, col)
	elif ltype == "TaperedCapsule":
		var r0 := maxf(0.0, float(lim.get("radius0", 0.05)))
		var r1 := maxf(0.0, float(lim.get("radius1", 0.03)))
		var length := maxf(0.0, float(lim.get("length", 0.10)))
		var half_l := length * 0.5
		var col := Color("22d3ee")
		if length <= absf(r0 - r1) + 1.0e-5:
			var fc := c + (b.y * half_l if r0 >= r1 else -b.y * half_l)
			var fr := maxf(r0, r1)
			_add_circle(fc, b.x, b.y, fr, col, 16)
			_add_circle(fc, b.y, b.z, fr, col, 16)
			_add_circle(fc, b.z, b.x, fr, col, 16)
		else:
			var top := c + b.y * half_l
			var bot := c - b.y * half_l
			# Both end spheres
			_add_circle(top, b.x, b.z, r0, col, 16)
			_add_circle(top, b.x, b.y, r0, col, 14)
			_add_circle(top, b.z, b.y, r0, col, 14)
			_add_circle(bot, b.x, b.z, r1, col, 16)
			_add_circle(bot, b.x, b.y, r1, col, 14)
			_add_circle(bot, b.z, b.y, r1, col, 14)
			# 4-way tangent connecting lines
			_add_line(top + b.x * r0, bot + b.x * r1, col)
			_add_line(top - b.x * r0, bot - b.x * r1, col)
			_add_line(top + b.z * r0, bot + b.z * r1, col)
			_add_line(top - b.z * r0, bot - b.z * r1, col)
	elif ltype == "Box":
		var ext := Vector3(lim.get("extent", Vector3(0.05, 0.05, 0.05)))
		var col := Color("facc15")
		var corners: Array[Vector3] = []
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					corners.append(world_xf * Vector3(sx * ext.x, sy * ext.y, sz * ext.z))
		for pair in [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]]:
			_add_line(corners[pair[0]], corners[pair[1]], col)
	elif ltype == "Planar":
		var col := Color("34d399")
		var s := 0.22
		var p0 := c + (-b.x - b.z) * s
		var p1 := c + (b.x - b.z) * s
		var p2 := c + (b.x + b.z) * s
		var p3 := c + (-b.x + b.z) * s
		_add_line(p0, p1, col)
		_add_line(p1, p2, col)
		_add_line(p2, p3, col)
		_add_line(p3, p0, col)
		_add_line(c, c + b.y * 0.14, Color("86efac"))

func _rebuild_debug_geometry(cam: Camera3D, actor: Node3D, rig: Skeleton3D) -> bool:
	if not is_instance_valid(_immediate):
		return false
	var is_xray := (view_mode == ViewMode.XRAY_BONES)
	var has_skel := (bool(overlays.render_skeleton) or is_xray) and is_instance_valid(rig) and rig.get_bone_count() > 0
	var has_frames := bool(overlays.local_frames) and is_instance_valid(rig) and rig.get_bone_count() > 0
	var has_trail := bool(overlays.extracted_motion) and root_trail.size() >= 2
	var has_tripod := bool(overlays.world_from_model)
	var has_bbox := bool(overlays.bounding_box)
	var kmod: Node = _find_kawaii_modifier(rig)
	var has_kawaii_colliders := (bool(overlays.get("kawaii_colliders", false)) or is_xray) and kmod != null and is_instance_valid(rig)
	var has_hand_ik: bool = is_instance_valid(actor) and ("modifier" in actor) and actor.modifier != null and bool(actor.modifier.get("hand_ik_active")) and not actor.modifier.hand_targets.is_empty()
	var has_attach_gizmos: bool = is_instance_valid(actor) and ("attachment_nodes" in actor) and not actor.attachment_nodes.is_empty() and bool(overlays.local_frames or overlays.render_skeleton)
	var has_burst: bool = is_instance_valid(actor) and ("active_particle_burst" in actor) and float(actor.active_particle_burst.get("ttl", 0.0)) > 0.0
	var any_3d: bool = (has_skel or has_frames or has_trail or has_tripod or has_bbox or has_kawaii_colliders or has_hand_ik or has_attach_gizmos or has_burst) and is_instance_valid(actor)
	var geom_changed := false
	if any_3d:
		_immediate.clear_surfaces()
		_immediate.surface_begin(Mesh.PRIMITIVE_LINES)
		var kawaii_info: Dictionary = kmod.call("get_debug_chain_info") if kmod != null else {}
		var k_anchors: Dictionary = kawaii_info.get("anchor_bones", {})
		var k_dynamics: Dictionary = kawaii_info.get("dynamic_bones", {})
		if has_skel:
			var count := rig.get_bone_count()
			for i in count:
				var pos := rig.global_transform * rig.get_bone_global_pose(i).origin
				var parent_idx := rig.get_bone_parent(i)
				var bname := rig.get_bone_name(i)
				var is_anchor: bool = k_anchors.has(i) or (bname.begins_with("KP_") and bname.ends_with("_00"))
				var is_dyn: bool = k_dynamics.has(i) or (bname.begins_with("KP_") and not is_anchor)
				var line_col := Color("ff6bcb") if is_dyn else (Color("fde047") if is_anchor else Color("4df3ff"))
				if parent_idx >= 0:
					var ppos := rig.global_transform * rig.get_bone_global_pose(parent_idx).origin
					_add_line(ppos, pos, line_col)
				if is_anchor:
					_add_diamond(pos, 0.028, Color("fde047"))
				else:
					var r := 0.018 if is_dyn else 0.022
					var jcol := Color("ff9de2") if is_dyn else Color("fde578")
					_add_line(pos - Vector3(r, 0, 0), pos + Vector3(r, 0, 0), jcol)
					_add_line(pos - Vector3(0, r, 0), pos + Vector3(0, r, 0), jcol)
					_add_line(pos - Vector3(0, 0, r), pos + Vector3(0, 0, r), jcol)
		if has_kawaii_colliders:
			for lim in kawaii_info.get("limits", []):
				if lim is Dictionary:
					_add_kawaii_collider(rig.global_transform, lim)
			# SyncBone debug visualization: cyan source->target lines + distance attenuation spheres
			for sl in kawaii_info.get("sync_links", []):
				if sl is Dictionary:
					var sp := rig.global_transform * Vector3(sl.get("source_pos", Vector3.ZERO))
					var tp := rig.global_transform * Vector3(sl.get("target_pos", Vector3.ZERO))
					_add_line(sp, tp, Color("06b6d4"))
					_add_diamond(sp, 0.024, Color("67e8f9"))
					if bool(sl.get("enable_attenuation", false)):
						var ir := float(sl.get("inner_radius", 0.0))
						var orad := float(sl.get("outer_radius", 0.0))
						if ir > 0.001:
							_add_circle(sp, Vector3.RIGHT, Vector3.UP, ir, Color("67e8f9"), 16)
							_add_circle(sp, Vector3.RIGHT, Vector3.FORWARD, ir, Color("67e8f9"), 16)
						if orad > 0.001:
							_add_circle(sp, Vector3.RIGHT, Vector3.UP, orad, Color("0891b2"), 16)
							_add_circle(sp, Vector3.RIGHT, Vector3.FORWARD, orad, Color("0891b2"), 16)
			# XPBD BoneConstraints / Sibling Net debug visualization: green mesh net lines
			for cl in kawaii_info.get("constraint_links", []):
				if cl is Dictionary:
					var p1 := rig.global_transform * Vector3(cl.get("pos1", Vector3.ZERO))
					var p2 := rig.global_transform * Vector3(cl.get("pos2", Vector3.ZERO))
					var net_col := Color("a3e635") if bool(cl.get("is_dummy", false)) else Color("4ade80")
					_add_line(p1, p2, net_col)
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
