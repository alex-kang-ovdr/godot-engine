@tool
extends Node3D
## In-scene 3D preview actor for Godot's built-in 3D Viewport.
## Renders PlayForge Motion Studio poses (85-bone Hero GLB, 114-bone Soldier GLB, or
## procedural articulated Mannequin), Amber parent-snapshot ghost, 3D bone overlay,
## and Two-Bone IK target/pole gizmos directly inside Godot's standard 3D Viewport —
## without creating any custom SubViewport or overriding the main screen.

signal bone_selected(bone_id: String)

var _body: Node3D = null
var _ghost: Node3D = null
var _skeleton_lines_mi: MeshInstance3D = null
var _ik_gizmo_mi: MeshInstance3D = null
var _grid_mi: MeshInstance3D = null

var _skin_skeleton: Skeleton3D = null
var _skin_bone_indices: Dictionary = {}
var _skin_loaded_id: String = ""
var _prev_selected_skin_joint: String = ""
var _skeleton_im: ImmediateMesh = null
var _ik_im: ImmediateMesh = null

var _joints: Dictionary = {}
var _limbs: Dictionary = {}
var _volumes: Dictionary = {}
var _ghost_joints: Dictionary = {}
var _ghost_limbs: Dictionary = {}
var _ghost_volumes: Dictionary = {}

var _bone_data: Array = []
var _pose_world: Dictionary = {}
var _reference_world: Dictionary = {}
var _ik_markers: Dictionary = {}
var _hud: Dictionary = {}
var _skeleton_signature: String = ""
var _selected: String = ""
var _show_skeleton: bool = false
var _show_grid: bool = true
var _built: bool = false
var _pending: Array = []

var _body_material: StandardMaterial3D
var _joint_material: StandardMaterial3D
var _selected_material: StandardMaterial3D
var _ghost_material: StandardMaterial3D
var _unit_sphere: SphereMesh

const SAGE := Color("a6c8ad")
const AMBER := Color("e7bf78")
const TEAL := Color("6fe3d0")


func _ready() -> void:
	_ensure_built()
	if not _pending.is_empty():
		show_pose(_pending[0], _pending[1], _pending[2], _pending[3])
		_pending.clear()


func _material(color: Color, metallic: float = 0.0, roughness: float = 0.7) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.metallic_specular = 0.25
	mat.roughness = roughness
	return mat


func _ensure_built() -> void:
	if _built and is_instance_valid(_body):
		return
	_body_material = _material(Color("829f8e"), 0.05, 0.72)
	_joint_material = _material(Color("3e615e"), 0.14, 0.65)
	_selected_material = _material(Color("e2ad58"), 0.08, 0.55)
	_selected_material.emission_enabled = true
	_selected_material.emission = Color("bc9054") * 0.22
	_ghost_material = _material(Color(0.92, 0.74, 0.42, 0.24))
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.cull_mode = BaseMaterial3D.CULL_BACK
	_ghost_material.no_depth_test = true

	var is_web: bool = OS.has_feature("web")
	_unit_sphere = SphereMesh.new()
	_unit_sphere.radius = 1.0
	_unit_sphere.height = 2.0
	_unit_sphere.radial_segments = 10 if is_web else 24
	_unit_sphere.rings = 6 if is_web else 12
	if is_web:
		var parent_node := get_parent()
		if parent_node != null:
			var key_light := parent_node.get_node_or_null("KeyLight")
			if key_light is DirectionalLight3D:
				(key_light as DirectionalLight3D).shadow_enabled = false

	for ch in get_children():
		remove_child(ch)
		ch.queue_free()

	_grid_mi = _build_reference_grid()
	_grid_mi.visible = _show_grid
	add_child(_grid_mi)

	_body = Node3D.new()
	_body.name = "PreviewRigBody"
	add_child(_body)

	_ghost = Node3D.new()
	_ghost.name = "ReferenceGhost"
	_ghost.visible = false
	add_child(_ghost)

	_skeleton_lines_mi = MeshInstance3D.new()
	_skeleton_lines_mi.name = "SkeletonOverlay3D"
	var sk_mat := StandardMaterial3D.new()
	sk_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sk_mat.vertex_color_use_as_albedo = true
	sk_mat.no_depth_test = true
	_skeleton_lines_mi.material_override = sk_mat
	add_child(_skeleton_lines_mi)

	_ik_gizmo_mi = MeshInstance3D.new()
	_ik_gizmo_mi.name = "IKGizmoOverlay3D"
	var ik_mat := StandardMaterial3D.new()
	ik_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ik_mat.vertex_color_use_as_albedo = true
	ik_mat.no_depth_test = true
	_ik_gizmo_mi.material_override = ik_mat
	add_child(_ik_gizmo_mi)

	_built = true


func _build_reference_grid() -> MeshInstance3D:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-16, 17):
		var off: float = float(i) * 0.25
		var c: Color = Color("466873") if i == 0 else (Color("344f58") if i % 4 == 0 else Color("243940"))
		im.surface_set_color(c)
		im.surface_add_vertex(Vector3(off, 0.002, -4.0))
		im.surface_add_vertex(Vector3(off, 0.002, 4.0))
		im.surface_add_vertex(Vector3(-4.0, 0.002, off))
		im.surface_add_vertex(Vector3(4.0, 0.002, off))
	im.surface_end()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	var mi := MeshInstance3D.new()
	mi.name = "MotionStageGrid"
	mi.mesh = im
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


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


func _volume_spec(id: String) -> Dictionary:
	var lower: String = id.to_lower()
	if lower.contains("hips") or lower.contains("pelvis"):
		return {"size": Vector3(0.19, 0.135, 0.115), "offset": Vector3(0, 0.01, 0)}
	if lower.contains("chest"):
		return {"size": Vector3(0.215, 0.19, 0.12), "offset": Vector3(0, -0.025, 0)}
	if lower.contains("spine"):
		return {"size": Vector3(0.145, 0.16, 0.10), "offset": Vector3(0, -0.025, 0)}
	if lower.contains("head"):
		return {"size": Vector3(0.108, 0.142, 0.102), "offset": Vector3(0, 0.055, 0)}
	if lower.contains("hand"):
		return {"size": Vector3(0.064, 0.035, 0.043), "offset": Vector3(-0.045 if lower.ends_with("_l") else 0.045, 0, 0)}
	if lower.contains("foot"):
		return {"size": Vector3(0.075, 0.042, 0.13), "offset": Vector3(0, -0.004, 0.06)}
	return {}


func _create_joint(id: String, parent: Node3D, is_ghost: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Joint_" + id.validate_node_name()
	mi.mesh = _unit_sphere
	mi.scale = Vector3.ONE * _joint_radius(id)
	mi.material_override = _ghost_material if is_ghost else _joint_material
	if is_ghost:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _create_limb(id: String, parent: Node3D, is_ghost: bool) -> MeshInstance3D:
	var is_web: bool = OS.has_feature("web")
	var mesh := CapsuleMesh.new()
	mesh.radius = _limb_radius(id)
	mesh.height = 1.0
	mesh.radial_segments = 10 if is_web else 20
	mesh.rings = 3 if is_web else 6
	var mi := MeshInstance3D.new()
	mi.name = "Limb_" + id.validate_node_name()
	mi.mesh = mesh
	mi.material_override = _ghost_material if is_ghost else _body_material
	if is_ghost:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _create_volume(id: String, parent: Node3D, is_ghost: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Body_" + id.validate_node_name()
	mi.mesh = _unit_sphere
	mi.material_override = _ghost_material if is_ghost else _body_material
	if is_ghost:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _rebuild(skeleton: Dictionary) -> void:
	_ensure_built()
	_skin_skeleton = null
	_skin_bone_indices.clear()
	_skin_loaded_id = ""
	for grp in [_body, _ghost]:
		for ch in grp.get_children():
			grp.remove_child(ch)
			ch.queue_free()
	for d in [_joints, _limbs, _volumes, _ghost_joints, _ghost_limbs, _ghost_volumes]:
		d.clear()

	_bone_data = skeleton.get("bones", [])
	var skel_id: String = str(skeleton.get("id", ""))
	if skel_id == "rig:hero_85" and FileAccess.file_exists("res://samples/hero/hero_skin.glb"):
		var builder = load("res://samples/hero/hero_demo_builder.gd")
		var io = load("res://addons/playforge_motion/io/motion_io.gd")
		if builder != null and io != null:
			var skel_node := Skeleton3D.new()
			skel_node.name = "SkinnedHero85"
			_body.add_child(skel_node)
			var indices: Dictionary = {}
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

	var has_skin: bool = is_instance_valid(_skin_skeleton) and not _skin_bone_indices.is_empty()
	var is_web: bool = OS.has_feature("web")
	_prev_selected_skin_joint = ""
	for bone in _bone_data:
		var id: String = str(bone.id)
		var jmi := _create_joint(id, _body, false)
		if has_skin:
			jmi.visible = false
		_joints[id] = jmi
		if not (has_skin and is_web):
			_ghost_joints[id] = _create_joint(id, _ghost, true)
			if bone.get("parentId") != null:
				if not has_skin:
					_limbs[id] = _create_limb(id, _body, false)
				_ghost_limbs[id] = _create_limb(id, _ghost, true)
			if not _volume_spec(id).is_empty():
				if not has_skin:
					_volumes[id] = _create_volume(id, _body, false)
				_ghost_volumes[id] = _create_volume(id, _ghost, true)


func show_pose(skeleton: Dictionary, world: Dictionary, selected_bone: String = "", ghost_world: Dictionary = {}) -> void:
	if not is_inside_tree():
		_pending = [skeleton, world, selected_bone, ghost_world]
		return
	_ensure_built()
	var bones_arr: Array = skeleton.get("bones", [])
	var first_id: String = str(bones_arr[0].id) if not bones_arr.is_empty() else ""
	var last_id: String = str(bones_arr[bones_arr.size() - 1].id) if not bones_arr.is_empty() else ""
	var sig: String = "%s:%d:%s:%s" % [str(skeleton.get("id", "")), bones_arr.size(), first_id, last_id]
	if sig != _skeleton_signature:
		_skeleton_signature = sig
		_rebuild(skeleton)

	_pose_world = world
	_reference_world = ghost_world
	_selected = selected_bone
	_apply_pose(world, _joints, _limbs, _volumes, false)
	_ghost.visible = not ghost_world.is_empty()
	if _ghost.visible:
		_apply_pose(ghost_world, _ghost_joints, _ghost_limbs, _ghost_volumes, true)
	_rebuild_skeleton_overlay_3d()
	_rebuild_ik_gizmos_3d()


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
		# Fast-path: hide previous selected joint and update only the currently selected joint sphere.
		if not _prev_selected_skin_joint.is_empty() and _prev_selected_skin_joint != _selected and joints.has(_prev_selected_skin_joint):
			(joints[_prev_selected_skin_joint] as MeshInstance3D).visible = false
		if joints.has(_selected) and world.has(_selected):
			var sel_j: MeshInstance3D = joints[_selected]
			sel_j.visible = true
			sel_j.transform = (world[_selected] as Transform3D) * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * (_joint_radius(_selected) * 1.15)), Vector3.ZERO)
			sel_j.material_override = _selected_material
			_prev_selected_skin_joint = _selected
		else:
			_prev_selected_skin_joint = ""
		return

	for bone in _bone_data:
		var id: String = str(bone.id)
		if not joints.has(id):
			continue
		var joint: MeshInstance3D = joints[id]
		if use_skin:
			# Keep selected joint subtly highlighted if skeleton overlay is off, otherwise hide mannequin primitives
			joint.visible = (id == _selected)
			if joint.visible and world.has(id):
				joint.transform = (world[id] as Transform3D) * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * (_joint_radius(id) * 1.15)), Vector3.ZERO)
				joint.material_override = _selected_material
			if limbs.has(id): limbs[id].visible = false
			if volumes.has(id): volumes[id].visible = false
			continue

		joint.visible = world.has(id)
		if limbs.has(id): limbs[id].visible = false
		if volumes.has(id): volumes[id].visible = world.has(id)
		if not world.has(id):
			continue
		var current: Transform3D = world[id]
		joint.transform = current * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * _joint_radius(id)), Vector3.ZERO)
		if bone.get("parentId") == null:
			joint.visible = _show_skeleton or id == _selected
		if not is_ghost:
			joint.material_override = _selected_material if id == _selected else _joint_material
		if volumes.has(id):
			var spec: Dictionary = _volume_spec(id)
			volumes[id].transform = current * Transform3D(Basis.IDENTITY.scaled(spec.size), spec.offset)
			if not is_ghost:
				volumes[id].material_override = _selected_material if id == _selected else _body_material
		if not limbs.has(id):
			continue
		var limb: MeshInstance3D = limbs[id]
		var parent_id: String = str(bone.get("parentId", ""))
		if not world.has(parent_id):
			continue
		var parent_xf: Transform3D = world[parent_id]
		var delta: Vector3 = current.origin - parent_xf.origin
		var dist: float = delta.length()
		var lower: String = id.to_lower()
		var enclosed: bool = lower.contains("hips") or lower.contains("pelvis") or lower.contains("spine") or lower.contains("chest") or lower.contains("upperleg")
		limb.visible = dist > 0.00001 and not enclosed
		if not limb.visible:
			continue
		var rot := Quaternion(Vector3.UP, delta / dist)
		limb.transform = Transform3D(Basis(rot).scaled_local(Vector3(1.0, dist, 1.0)), (current.origin + parent_xf.origin) * 0.5)
		if not is_ghost:
			limb.material_override = _selected_material if parent_id == _selected else _body_material


func _rebuild_skeleton_overlay_3d() -> void:
	if not is_instance_valid(_skeleton_lines_mi):
		return
	var segs: Array = []
	if _show_skeleton:
		for bone in _bone_data:
			var id: String = str(bone.id)
			var pid: String = str(bone.get("parentId", ""))
			if _pose_world.has(id) and _pose_world.has(pid):
				var col: Color = AMBER if (id == _selected or pid == _selected) else SAGE
				segs.append([(_pose_world[pid] as Transform3D).origin, (_pose_world[id] as Transform3D).origin, col])
	if not _reference_world.is_empty():
		for bone in _bone_data:
			var id: String = str(bone.id)
			var pid: String = str(bone.get("parentId", ""))
			if _reference_world.has(id) and _reference_world.has(pid):
				segs.append([(_reference_world[pid] as Transform3D).origin, (_reference_world[id] as Transform3D).origin, Color(AMBER, 0.72)])
	if segs.is_empty():
		if _skeleton_im != null:
			_skeleton_im.clear_surfaces()
		_skeleton_lines_mi.visible = false
		return
	if _skeleton_im == null:
		_skeleton_im = ImmediateMesh.new()
		_skeleton_lines_mi.mesh = _skeleton_im
	else:
		_skeleton_im.clear_surfaces()
	_skeleton_im.surface_begin(Mesh.PRIMITIVE_LINES)
	for s in segs:
		_skeleton_im.surface_set_color(s[2] as Color)
		_skeleton_im.surface_add_vertex(s[0] as Vector3)
		_skeleton_im.surface_add_vertex(s[1] as Vector3)
	_skeleton_im.surface_end()
	_skeleton_lines_mi.visible = true


func _rebuild_ik_gizmos_3d() -> void:
	if not is_instance_valid(_ik_gizmo_mi):
		return
	if _ik_markers.is_empty():
		_ik_gizmo_mi.mesh = null
		return
	var lines: Array = []
	for marker in _ik_markers.values():
		var t_arr: Array = marker.get("target", [])
		var p_arr: Array = marker.get("pole", [])
		var tip_arr: Array = marker.get("tip", [])
		if t_arr.size() != 3 or p_arr.size() != 3 or tip_arr.size() != 3:
			continue
		var target := Vector3(float(t_arr[0]), float(t_arr[1]), float(t_arr[2]))
		var pole := Vector3(float(p_arr[0]), float(p_arr[1]), float(p_arr[2]))
		var tip := Vector3(float(tip_arr[0]), float(tip_arr[1]), float(tip_arr[2]))
		var col: Color = AMBER if bool(marker.get("clamped", false)) else TEAL
		var r: float = 0.055
		for ax in [Vector3(r, 0, 0), Vector3(0, r, 0), Vector3(0, 0, r)]:
			lines.append([target - ax, target + ax, col])
		lines.append([tip, target, col])
		var pr: float = 0.038
		for ax in [Vector3(pr, 0, 0), Vector3(0, pr, 0), Vector3(0, 0, pr)]:
			lines.append([pole - ax, pole + ax, AMBER])
		var root_id: String = str(marker.get("root_bone", ""))
		if _pose_world.has(root_id):
			lines.append([(_pose_world[root_id] as Transform3D).origin, pole, Color(AMBER, 0.55)])
	if lines.is_empty():
		if _ik_im != null:
			_ik_im.clear_surfaces()
		_ik_gizmo_mi.visible = false
		return
	if _ik_im == null:
		_ik_im = ImmediateMesh.new()
		_ik_gizmo_mi.mesh = _ik_im
	else:
		_ik_im.clear_surfaces()
	_ik_im.surface_begin(Mesh.PRIMITIVE_LINES)
	for l in lines:
		_ik_im.surface_set_color(l[2] as Color)
		_ik_im.surface_add_vertex(l[0] as Vector3)
		_ik_im.surface_add_vertex(l[1] as Vector3)
	_ik_im.surface_end()
	_ik_gizmo_mi.visible = true


func set_show_skeleton(value: bool) -> void:
	_show_skeleton = value
	if not _pose_world.is_empty():
		_apply_pose(_pose_world, _joints, _limbs, _volumes, false)
	_rebuild_skeleton_overlay_3d()


func set_show_grid(value: bool) -> void:
	_show_grid = value
	if is_instance_valid(_grid_mi):
		_grid_mi.visible = value


func set_show_hud(_value: bool) -> void:
	pass


func set_front_view(_value: bool) -> void:
	pass


func set_hud_metadata(metadata: Dictionary) -> void:
	_hud = metadata.duplicate(true)


func get_hud_metadata() -> Dictionary:
	return _hud


func set_ik_markers(markers: Dictionary) -> void:
	_ik_markers = markers.duplicate(true)
	_rebuild_ik_gizmos_3d()


func get_pose_world() -> Dictionary:
	return _pose_world


func get_selected_bone() -> String:
	return _selected


func get_bone_count() -> int:
	return _bone_data.size()


func pick_bone_ray(ray_origin: Vector3, ray_dir: Vector3, max_radius: float = 0.085) -> String:
	var dir: Vector3 = ray_dir.normalized()
	var best_id: String = ""
	var best_dist: float = max_radius
	for id in _pose_world.keys():
		var wp: Vector3 = global_transform * (_pose_world[id] as Transform3D).origin
		var t: float = (wp - ray_origin).dot(dir)
		if t <= 0.05:
			continue
		var closest: Vector3 = ray_origin + dir * t
		var perp: float = wp.distance_to(closest)
		if perp < best_dist:
			best_dist = perp
			best_id = str(id)
	return best_id
