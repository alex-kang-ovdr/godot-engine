@tool
extends SubViewportContainer
## Native studio preview. All body and reference geometry uses sampled FK transforms.
const MotionFont = preload("res://addons/playforge_motion/ui/motion_font.gd")

signal bone_selected(bone_id: String)

class PreviewOverlay extends Control:
	var host
	func _draw() -> void:
		if is_instance_valid(host): host._draw_overlay(self)

var _viewport: SubViewport
var _world: Node3D
var _camera: Camera3D
var _body: Node3D
var _ghost: Node3D
var _skin_skeleton: Skeleton3D = null
var _skin_bone_indices: Dictionary = {}
var _skin_loaded_id: String = ""
var _overlay: Control
var _joints: Dictionary = {}
var _limbs: Dictionary = {}
var _ghost_joints: Dictionary = {}
var _ghost_limbs: Dictionary = {}
var _volumes: Dictionary = {}
var _ghost_volumes: Dictionary = {}
var _shadows: Dictionary = {}
var _bone_data: Array = []
var _pose_world: Dictionary = {}
var _reference_world: Dictionary = {}
var _ik_markers: Dictionary = {}
var _skeleton_signature: String = ""
var _selected: String = ""
var _front_view: bool = false
var _show_skeleton: bool = false
var _show_hud: bool = true
var _hud: Dictionary = {}
var _yaw: float = -0.38
var _pitch: float = 0.16
var _distance: float = 3.65
var _focus: Vector3 = Vector3(0, 0.98, 0)
var _orbiting: bool = false
var _pending: Array = []
var _body_material: StandardMaterial3D
var _joint_material: StandardMaterial3D
var _selected_material: StandardMaterial3D
var _ghost_material: StandardMaterial3D
var _unit_sphere: SphereMesh
const SAGE = Color("a6c8ad")
const AMBER = Color("e7bf78")
const MUTED = Color("829ba0")


func _ready() -> void:
	custom_minimum_size = custom_minimum_size.max(Vector2(240, 180))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	tooltip_text = "실제 키 데이터의 FK 프리뷰\n본 클릭: 선택 · 오른쪽 드래그: 카메라 회전 · 휠: 확대/축소"
	_build_scene()
	resized.connect(_refresh_overlay)
	if not _pending.is_empty():
		show_pose(_pending[0], _pending[1], _pending[2], _pending[3])
		_pending.clear()


func _material(color: Color, metallic: float = 0.0, roughness: float = 0.7) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.metallic_specular = 0.25
	material.roughness = roughness
	return material


func _build_scene() -> void:
	_body_material = _material(Color("829f8e"), 0.05, 0.72)
	_joint_material = _material(Color("3e615e"), 0.14, 0.65)
	_selected_material = _material(Color("c19b5d"), 0.05, 0.70)
	_selected_material.emission_enabled = true
	_selected_material.emission = Color("bc9054") * 0.09
	_ghost_material = _material(Color(0.89, 0.72, 0.45, 0.14))
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.cull_mode = BaseMaterial3D.CULL_BACK
	_ghost_material.no_depth_test = true
	_unit_sphere = SphereMesh.new()
	_unit_sphere.radius = 1.0
	_unit_sphere.height = 2.0
	_unit_sphere.radial_segments = 32
	_unit_sphere.rings = 16
	_viewport = SubViewport.new()
	_viewport.name = "MotionPreviewViewport"
	_viewport.own_world_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.physics_object_picking = false
	add_child(_viewport)
	_world = Node3D.new()
	_world.name = "PreviewWorld"
	_viewport.add_child(_world)
	var environment_node = WorldEnvironment.new()
	var environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("192c35")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("b8cfca")
	environment.ambient_light_energy = 0.23
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment_node.environment = environment
	_world.add_child(environment_node)
	var key_light = DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-46, -32, 0)
	key_light.light_color = Color("f4efdd")
	key_light.light_energy = 0.55
	key_light.shadow_enabled = true
	_world.add_child(key_light)
	var fill_light = DirectionalLight3D.new()
	fill_light.rotation_degrees = Vector3(-18, 145, 0)
	fill_light.light_color = Color("8cb9b7")
	fill_light.light_energy = 0.20
	_world.add_child(fill_light)
	var floor_mesh = PlaneMesh.new()
	floor_mesh.size = Vector2(80, 80)
	var floor_instance = MeshInstance3D.new()
	floor_instance.name = "StudioFloor"
	floor_instance.mesh = floor_mesh
	floor_instance.material_override = _material(Color("0e1c24"), 0.0, 1.0)
	floor_instance.position.y = -0.035
	_world.add_child(floor_instance)
	_add_grid()
	_add_contact_shadows()
	_body = Node3D.new()
	_body.name = "AnimatedMannequin"
	_world.add_child(_body)
	_ghost = Node3D.new()
	_ghost.name = "ReferenceGhost"
	_ghost.visible = false
	_world.add_child(_ghost)
	_camera = Camera3D.new()
	_camera.name = "PreviewCamera"
	_camera.fov = 38.0
	_camera.near = 0.02
	_camera.far = 100.0
	_camera.current = true
	_world.add_child(_camera)
	_overlay = PreviewOverlay.new()
	_overlay.host = self
	_overlay.name = "StudioHUD"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_update_camera()


func _add_grid() -> void:
	var mesh = ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-20, 21):
		var offset: float = float(i) * 0.25
		var color = Color("3b555b") if i % 4 == 0 else Color("2b4249")
		color = color.lerp(Color("243a42"), pow(absf(float(i)) / 20.0, 1.5))
		mesh.surface_set_color(color)
		mesh.surface_add_vertex(Vector3(offset, -0.028, -5))
		mesh.surface_add_vertex(Vector3(offset, -0.028, 5))
		mesh.surface_add_vertex(Vector3(-5, -0.028, offset))
		mesh.surface_add_vertex(Vector3(5, -0.028, offset))
	mesh.surface_end()
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	var instance = MeshInstance3D.new()
	instance.name = "QuarterMeterGrid"
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world.add_child(instance)


func _add_contact_shadows() -> void:
	var shader = Shader.new()
	shader.code = "shader_type spatial; render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled; void fragment(){ float d=length((UV-vec2(0.5))*2.0); ALBEDO=vec3(0.035,0.06,0.065); ALPHA=(1.0-smoothstep(0.02,1.0,d))*0.28; }"
	var material = ShaderMaterial.new()
	material.shader = shader
	for id in ["body", "left", "right"]:
		var plane = PlaneMesh.new()
		plane.size = Vector2(1.05, 0.68) if id == "body" else Vector2(0.32, 0.45)
		var shadow = MeshInstance3D.new()
		shadow.name = "ContactShadow_" + id
		shadow.mesh = plane
		shadow.material_override = material
		shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shadow.position.y = -0.024
		_world.add_child(shadow)
		_shadows[id] = shadow


func _joint_radius(id: String) -> float:
	var lower: String = id.to_lower()
	if lower.contains("root"): return 0.018
	if lower.contains("leg"): return 0.046
	if lower.contains("arm"): return 0.033
	return 0.027


func _limb_radius(id: String) -> float:
	var lower: String = id.to_lower()
	if lower.contains("head"): return 0.042
	if lower.contains("lowerleg"): return 0.078
	if lower.contains("foot"): return 0.059
	if lower.contains("lowerarm"): return 0.055
	if lower.contains("upperarm"): return 0.062
	if lower.contains("hand"): return 0.043
	return 0.042


func _create_joint(id: String, parent: Node3D, is_ghost: bool) -> MeshInstance3D:
	var instance = MeshInstance3D.new()
	instance.name = "Joint_" + id.validate_node_name()
	instance.mesh = _unit_sphere
	instance.scale = Vector3.ONE * _joint_radius(id)
	instance.material_override = _ghost_material if is_ghost else _joint_material
	if is_ghost: instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	return instance


func _create_limb(id: String, parent: Node3D, is_ghost: bool) -> MeshInstance3D:
	var mesh = CapsuleMesh.new()
	mesh.radius = _limb_radius(id)
	mesh.height = 1.0
	mesh.radial_segments = 24
	mesh.rings = 8
	var instance = MeshInstance3D.new()
	instance.name = "Limb_" + id.validate_node_name()
	instance.mesh = mesh
	instance.material_override = _ghost_material if is_ghost else _body_material
	if is_ghost: instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	return instance


func _volume_spec(id: String) -> Dictionary:
	var lower: String = id.to_lower()
	if lower.contains("hips") or lower.contains("pelvis"):
		return {"size":Vector3(0.19, 0.135, 0.115), "offset":Vector3(0, 0.01, 0)}
	if lower.contains("chest"):
		return {"size":Vector3(0.215, 0.19, 0.12), "offset":Vector3(0, -0.025, 0)}
	if lower.contains("spine"):
		return {"size":Vector3(0.145, 0.16, 0.10), "offset":Vector3(0, -0.025, 0)}
	if lower.contains("head"):
		return {"size":Vector3(0.108, 0.142, 0.102), "offset":Vector3(0, 0.055, 0)}
	if lower.contains("hand"):
		return {"size":Vector3(0.064, 0.035, 0.043), "offset":Vector3(-0.045 if lower.ends_with("_l") else 0.045, 0, 0)}
	if lower.contains("foot"):
		return {"size":Vector3(0.075, 0.042, 0.13), "offset":Vector3(0, -0.004, 0.06)}
	return {}


func _create_volume(id: String, parent: Node3D, is_ghost: bool) -> MeshInstance3D:
	var instance = MeshInstance3D.new()
	instance.name = "Body_" + id.validate_node_name()
	instance.mesh = _unit_sphere
	instance.material_override = _ghost_material if is_ghost else _body_material
	if is_ghost: instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	return instance


func _rebuild(skeleton: Dictionary) -> void:
	_shadows.left.visible = false
	_shadows.right.visible = false
	_skin_skeleton = null
	_skin_bone_indices.clear()
	_skin_loaded_id = ""
	for group in [_body, _ghost]:
		for child in group.get_children():
			group.remove_child(child)
			child.queue_free()
	for data in [_joints, _limbs, _ghost_joints, _ghost_limbs, _volumes, _ghost_volumes]: data.clear()
	_bone_data = skeleton.get("bones", [])
	# If this skeleton has a registered GLB skin (e.g. Hero 85-bone), attach the real skinned mesh.
	var skel_id := str(skeleton.get("id", ""))
	if skel_id == "rig:hero_85" and FileAccess.file_exists("res://samples/hero/hero_skin.glb"):
		var builder = load("res://samples/hero/hero_demo_builder.gd")
		var io = load("res://addons/playforge_motion/io/motion_io.gd")
		if builder != null and io != null:
			var skel_node := Skeleton3D.new()
			skel_node.name = "SkinnedRig"
			_body.add_child(skel_node)
			var indices := {}
			for b in _bone_data:
				skel_node.add_bone(str(b.id))
				indices[str(b.id)] = skel_node.get_bone_count() - 1
			for b in _bone_data:
				var idx: int = int(indices[str(b.id)])
				if b.get("parentId") != null and indices.has(str(b.parentId)):
					skel_node.set_bone_parent(idx, int(indices[str(b.parentId)]))
				var trn: Array = b.get("translation", [0.0, 0.0, 0.0])
				var rot: Array = b.get("rotation", [0.0, 0.0, 0.0])
				var scl: Array = b.get("scale", [1.0, 1.0, 1.0])
				var rest := Transform3D(io.rotation_basis(rot).scaled_local(Vector3(float(scl[0]), float(scl[1]), float(scl[2]))), Vector3(float(trn[0]), float(trn[1]), float(trn[2])))
				skel_node.set_bone_rest(idx, rest)
				skel_node.set_bone_pose_position(idx, rest.origin)
				skel_node.set_bone_pose_rotation(idx, rest.basis.orthonormalized().get_rotation_quaternion().normalized())
				skel_node.set_bone_pose_scale(idx, rest.basis.get_scale())
			var res: Dictionary = builder.load_hero_skin_on_skeleton(skel_node)
			if res.get("ok", false):
				_skin_skeleton = skel_node
				_skin_bone_indices = indices
				_skin_loaded_id = skel_id
			else:
				_body.remove_child(skel_node)
				skel_node.free()
	for bone in _bone_data:
		var id: String = str(bone.id)
		_joints[id] = _create_joint(id, _body, false)
		_ghost_joints[id] = _create_joint(id, _ghost, true)
		if bone.get("parentId") != null:
			_limbs[id] = _create_limb(id, _body, false)
			_ghost_limbs[id] = _create_limb(id, _ghost, true)
		if not _volume_spec(id).is_empty():
			_volumes[id] = _create_volume(id, _body, false)
			_ghost_volumes[id] = _create_volume(id, _ghost, true)


func show_pose(skeleton: Dictionary, world: Dictionary, selected_bone: String = "", ghost_world: Dictionary = {}) -> void:
	if not is_instance_valid(_viewport):
		_pending = [skeleton, world, selected_bone, ghost_world]
		return
	var ids: PackedStringArray = []
	for bone in skeleton.get("bones", []): ids.append(str(bone.id) + ":" + str(bone.get("parentId", "")))
	var signature: String = str(skeleton.get("id", "")) + "/" + ",".join(ids)
	if signature != _skeleton_signature:
		_skeleton_signature = signature
		_rebuild(skeleton)
	_pose_world = world
	_reference_world = ghost_world
	_selected = selected_bone
	_apply_pose(world, _joints, _limbs, _volumes, false)
	_ghost.visible = not ghost_world.is_empty()
	if _ghost.visible: _apply_pose(ghost_world, _ghost_joints, _ghost_limbs, _ghost_volumes, true)
	for bone in _bone_data:
		var id: String = str(bone.id)
		if bone.get("parentId") == null and world.has(id):
			var root_transform: Transform3D = world[id]
			_focus.x = root_transform.origin.x
			_focus.z = root_transform.origin.z
			_shadows.body.position = Vector3(_focus.x, -0.024, _focus.z)
		if id.to_lower().contains("foot") and world.has(id):
			var current: Transform3D = world[id]
			var side: String = "left" if id.to_lower().ends_with("_l") else "right"
			_shadows[side].position = Vector3(current.origin.x, -0.022, current.origin.z + 0.04)
			_shadows[side].visible = current.origin.y < 0.45
	_update_camera()


func _apply_pose(world: Dictionary, joints: Dictionary, limbs: Dictionary, volumes: Dictionary, is_ghost: bool) -> void:
	var use_skin: bool = (not is_ghost) and is_instance_valid(_skin_skeleton) and not _skin_bone_indices.is_empty()
	if use_skin:
		for bone in _bone_data:
			var bid: String = str(bone.id)
			if not world.has(bid) or not _skin_bone_indices.has(bid):
				continue
			var idx: int = int(_skin_bone_indices[bid])
			var w_cur: Transform3D = world[bid]
			var pid = bone.get("parentId")
			var local_xf: Transform3D = w_cur
			if pid != null and world.has(str(pid)):
				local_xf = (world[str(pid)] as Transform3D).affine_inverse() * w_cur
			_skin_skeleton.set_bone_pose_position(idx, local_xf.origin)
			_skin_skeleton.set_bone_pose_rotation(idx, local_xf.basis.orthonormalized().get_rotation_quaternion().normalized())
			_skin_skeleton.set_bone_pose_scale(idx, local_xf.basis.get_scale())
	for bone in _bone_data:
		var id: String = str(bone.id)
		var joint: MeshInstance3D = joints[id]
		if use_skin:
			joint.visible = false
			if limbs.has(id): limbs[id].visible = false
			if volumes.has(id): volumes[id].visible = false
			continue
		joint.visible = world.has(id)
		if limbs.has(id): limbs[id].visible = false
		if volumes.has(id): volumes[id].visible = world.has(id)
		if not world.has(id): continue
		var current: Transform3D = world[id]
		joint.transform = current * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * _joint_radius(id)), Vector3.ZERO)
		if bone.get("parentId") == null: joint.visible = _show_skeleton or id == _selected
		if not is_ghost: joint.material_override = _selected_material if id == _selected else _joint_material
		if volumes.has(id):
			var spec = _volume_spec(id)
			volumes[id].transform = current * Transform3D(Basis.IDENTITY.scaled(spec.size), spec.offset)
			if not is_ghost: volumes[id].material_override = _selected_material if id == _selected else _body_material
		if not limbs.has(id): continue
		var limb: MeshInstance3D = limbs[id]
		var parent_id: String = str(bone.get("parentId", ""))
		if not world.has(parent_id): continue
		var parent: Transform3D = world[parent_id]
		var delta: Vector3 = current.origin - parent.origin
		var distance: float = delta.length()
		var lower: String = id.to_lower()
		# Body volumes enclose these anatomical connectors. Root-to-hips is a rig
		# control, not an anatomical limb; it remains available in the skeleton overlay.
		var enclosed: bool = lower.contains("hips") or lower.contains("pelvis") or lower.contains("spine") or lower.contains("chest") or lower.contains("upperleg")
		limb.visible = distance > 0.00001 and not enclosed
		if not limb.visible: continue
		var rotation = Quaternion(Vector3.UP, delta / distance)
		# Capsule height is local Y. Global scaling after rotation flattens diagonal
		# arms and moves their endpoints away from the sampled parent/child joints.
		limb.transform = Transform3D(Basis(rotation).scaled_local(Vector3(1, distance, 1)), (current.origin + parent.origin) * 0.5)
		if not is_ghost: limb.material_override = _selected_material if parent_id == _selected else _body_material


func set_show_skeleton(value: bool) -> void:
	_show_skeleton = value
	if not _pose_world.is_empty(): _apply_pose(_pose_world, _joints, _limbs, _volumes, false)
	_refresh_overlay()


func set_show_hud(value: bool) -> void:
	_show_hud = value
	_refresh_overlay()


func set_hud_metadata(metadata: Dictionary) -> void:
	_hud = metadata.duplicate(true)
	_refresh_overlay()


func set_ik_markers(markers: Dictionary) -> void:
	_ik_markers = markers.duplicate(true)
	_refresh_overlay()


func set_front_view(value: bool) -> void:
	_front_view = value
	_update_camera()


func _update_camera() -> void:
	if not is_instance_valid(_camera): return
	var yaw: float = 0.0 if _front_view else _yaw
	var pitch: float = 0.04 if _front_view else _pitch
	var offset = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * _distance
	_camera.position = _focus + offset
	_camera.look_at(_focus, Vector3.UP)
	_refresh_overlay()


func _refresh_overlay() -> void:
	if is_instance_valid(_overlay): _overlay.queue_redraw()


func _project(point: Vector3) -> Vector2:
	# SubViewport rendering size can differ briefly while parent containers resize.
	var screen: Vector2 = _camera.unproject_position(point)
	return screen * size / Vector2(maxi(1, _viewport.size.x), maxi(1, _viewport.size.y))


func _draw_overlay(canvas: Control) -> void:
	if not is_instance_valid(_camera): return
	var font: Font = MotionFont.get_ui_font()
	if _show_skeleton: _draw_skeleton(canvas, _pose_world, Color(SAGE, 0.52))
	if not _reference_world.is_empty(): _draw_skeleton(canvas, _reference_world, Color(AMBER, 0.65))
	_draw_ik_markers(canvas)
	if _pose_world.has(_selected):
		var selected_transform: Transform3D = _pose_world[_selected]
		if not _camera.is_position_behind(selected_transform.origin):
			var p: Vector2 = _project(selected_transform.origin)
			canvas.draw_arc(p, 9.0, 0, TAU, 36, AMBER, 1.4, true)
			canvas.draw_circle(p, 2.0, AMBER)
	if not _show_hud: return
	canvas.draw_string(font, Vector2(14, 22), str(_hud.get("mode", "AUTHOR")) + "  /  POSE PREVIEW", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, SAGE)
	var clip_name: String = str(_hud.get("clip_name", ""))
	if clip_name != "": canvas.draw_string(font, Vector2(14, 40), clip_name, HORIZONTAL_ALIGNMENT_LEFT, maxf(80, size.x - 110), 13, Color("d5e0d8"))
	if _hud.has("frame"):
		var frame_label: String = "%03df" % int(_hud.frame)
		canvas.draw_string(font, Vector2(size.x - 57, 22), frame_label, HORIZONTAL_ALIGNMENT_LEFT, 48, 12, AMBER)
	var compare: bool = not _reference_world.is_empty()
	if compare:
		canvas.draw_circle(Vector2(18, 58), 3, AMBER)
		canvas.draw_string(font, Vector2(28, 62), str(_hud.get("comparison_label", "REFERENCE")), HORIZONTAL_ALIGNMENT_LEFT, maxf(80, size.x - 70), 10, AMBER)
	var selected_label: String = _selected if _selected != "" else "%d BONES" % _bone_data.size()
	canvas.draw_circle(Vector2(17, size.y - 32), 2.5, AMBER if _selected != "" else SAGE)
	canvas.draw_string(font, Vector2(27, size.y - 28), selected_label, HORIZONTAL_ALIGNMENT_LEFT, maxf(90, size.x - 90), 11, Color("c9d6cf"))
	var footer: String = "FRONT" if _front_view else "PERSPECTIVE"
	if _hud.has("fps"): footer += "  ·  %d FPS" % int(_hud.fps)
	canvas.draw_string(font, Vector2(14, size.y - 12), footer + "  ·  RMB orbit", HORIZONTAL_ALIGNMENT_LEFT, maxf(90, size.x - 80), 9, MUTED)
	var center: Vector2 = Vector2(size.x - 37, size.y - 34)
	var axes = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	var colors = [Color("c98a7b"), SAGE, Color("83a9c2")]
	for i in 3:
		var projected: Vector3 = _camera.global_transform.basis.inverse() * axes[i]
		var endpoint: Vector2 = center + Vector2(projected.x, -projected.y) * 18
		canvas.draw_line(center, endpoint, colors[i], 1.4, true)
		canvas.draw_string(font, endpoint + Vector2(-3, 3), "XYZ"[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, colors[i])


func _draw_skeleton(canvas: Control, world: Dictionary, color: Color) -> void:
	for bone in _bone_data:
		var id: String = str(bone.id)
		if not world.has(id): continue
		var current: Transform3D = world[id]
		if _camera.is_position_behind(current.origin): continue
		var p: Vector2 = _project(current.origin)
		canvas.draw_circle(p, 2.0, color)
		var parent_id: String = str(bone.get("parentId", ""))
		if world.has(parent_id):
			var parent: Transform3D = world[parent_id]
			if not _camera.is_position_behind(parent.origin): canvas.draw_line(_project(parent.origin), p, color, 1.0, true)


func _draw_ik_markers(canvas: Control) -> void:
	var font: Font = MotionFont.get_ui_font()
	var target_color := Color("8ccfd0")
	for marker in _ik_markers.values():
		var target_data = marker.get("target", [])
		var pole_data = marker.get("pole", [])
		var tip_data = marker.get("tip", [])
		if target_data.size() != 3 or pole_data.size() != 3 or tip_data.size() != 3: continue
		var target := Vector3(target_data[0], target_data[1], target_data[2])
		var pole := Vector3(pole_data[0], pole_data[1], pole_data[2])
		var tip := Vector3(tip_data[0], tip_data[1], tip_data[2])
		var color := AMBER if bool(marker.get("clamped", false)) else target_color
		if not _camera.is_position_behind(target):
			var point := _project(target)
			canvas.draw_arc(point, 8.0, 0, TAU, 32, color, 1.6, true)
			canvas.draw_line(point - Vector2(12, 0), point + Vector2(12, 0), color, 1.0, true)
			canvas.draw_line(point - Vector2(0, 12), point + Vector2(0, 12), color, 1.0, true)
			var text_position := Vector2(clampf(point.x + 13, 8, maxf(8, size.x - 135)), clampf(point.y - 12, 70, maxf(70, size.y - 60)))
			var residual := float(marker.get("tip_distance", 0)) * 1000.0
			canvas.draw_string(font, text_position, "TARGET  %.1f mm%s" % [residual, " / CLAMP" if marker.get("clamped", false) else ""], HORIZONTAL_ALIGNMENT_LEFT, 150, 10, color)
			if not _camera.is_position_behind(tip): canvas.draw_line(_project(tip), point, Color(color, 0.75), 1.0, true)
		if not _camera.is_position_behind(pole):
			var point := _project(pole)
			var diamond := PackedVector2Array([point + Vector2(0, -5), point + Vector2(5, 0), point + Vector2(0, 5), point + Vector2(-5, 0), point + Vector2(0, -5)])
			canvas.draw_polyline(diamond, AMBER, 1.3, true)
			canvas.draw_string(font, point + Vector2(9, 4), "POLE", HORIZONTAL_ALIGNMENT_LEFT, 45, 9, AMBER)
			var root_id := str(marker.get("root_bone", ""))
			if _pose_world.has(root_id):
				var root_point: Vector3 = _pose_world[root_id].origin
				if not _camera.is_position_behind(root_point): canvas.draw_line(_project(root_point), point, Color(AMBER, 0.28), 1.0, true)


func _gui_input(event: InputEvent) -> void:
	if not is_instance_valid(_camera): return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_orbiting = event.pressed
			grab_focus()
			accept_event()
		elif event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			_distance = clampf(_distance * (0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1), 1.2, 14.0)
			_update_camera()
			accept_event()
		elif event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			var nearest: String = ""
			var distance: float = 20.0
			for id in _pose_world:
				var transform: Transform3D = _pose_world[id]
				if _camera.is_position_behind(transform.origin): continue
				var candidate: float = _project(transform.origin).distance_to(event.position)
				if candidate < distance:
					distance = candidate
					nearest = str(id)
			if not nearest.is_empty(): bone_selected.emit(nearest)
			accept_event()
	elif event is InputEventMouseMotion and _orbiting:
		_front_view = false
		_yaw -= event.relative.x * 0.007
		_pitch = clampf(_pitch + event.relative.y * 0.005, -0.3, 1.2)
		_update_camera()
		accept_event()


func _exit_tree() -> void:
	_pending.clear()
	_pose_world = {}
	_reference_world = {}
	_ik_markers = {}
	for data in [_joints, _limbs, _ghost_joints, _ghost_limbs, _volumes, _ghost_volumes, _shadows]: data.clear()
	if is_instance_valid(_overlay): _overlay.host = null
