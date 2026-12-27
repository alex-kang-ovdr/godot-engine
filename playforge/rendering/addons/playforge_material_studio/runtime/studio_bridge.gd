class_name PlayForgeMaterialStudioBridge
extends Node

## Optional scene node that discovers installed PlayForge Material addons
## and synchronizes debug_view_mode and environment uniforms across them.

const Registry := preload("addon_registry.gd")
const Bus := preload("uniform_bus.gd")

@export var target := NodePath("..")
@export var view_mode: int = 0:
	set(value):
		view_mode = value
		_bus.set_debug_view_mode(view_mode)
@export var sun_direction := Vector3(0.4, 0.8, 0.4)
@export var exposure := 1.0
@export var wind := 0.0

var _bus := Bus.new()


func detect_installed() -> PackedStringArray:
	return Registry.installed_keys()


func scan_and_bind_target() -> int:
	_bus.unbind_all()
	var root := get_node_or_null(target)
	if root == null:
		return 0
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.push_front(root)
	for node in meshes:
		var instance := node as MeshInstance3D
		if instance.material_override:
			_bus.bind(instance.material_override)
		if instance.mesh:
			for i in instance.mesh.get_surface_count():
				var override_mat := instance.get_surface_override_material(i)
				if override_mat:
					_bus.bind(override_mat)
				else:
					var base_mat := instance.mesh.surface_get_material(i)
					if base_mat:
						_bus.bind(base_mat)
	return _bus.bound_count()


func sync_environment(seconds := 0.0) -> void:
	_bus.update_environment(seconds, sun_direction, exposure, wind)
	_bus.set_debug_view_mode(view_mode)


func create_yebis_profile(preset := "mobile_balanced") -> Resource:
	var script := Registry.load_script("yebis", "resources/yebis_profile.gd")
	if script == null:
		return null
	var method_name := "create_preset_" + preset
	if script.has_method(method_name):
		return script.call(method_name) as Resource
	if script.has_method("create_preset_mobile_balanced"):
		return script.call("create_preset_mobile_balanced") as Resource
	return null


func setup_unreal_studio(root: Node3D, camera: Camera3D) -> Dictionary:
	var script := Registry.load_script("unreal", "runtime/studio.gd")
	if script == null or not script.has_method("setup"):
		return {}
	return script.call("setup", root, camera) as Dictionary


func setup_unreal_stage(host: Node3D, camera: Camera3D, for_standard_pbr := false, default_bg := "arena") -> Dictionary:
	var script := Registry.load_script("unreal", "runtime/stage_background.gd")
	if script == null or not script.has_method("setup"):
		return {}
	return script.call("setup", host, camera, for_standard_pbr, default_bg) as Dictionary


func apply_unreal_stage(rig: Dictionary, bg_id: String) -> String:
	var script := Registry.load_script("unreal", "runtime/stage_background.gd")
	if script == null or not script.has_method("apply"):
		return ""
	return str(script.call("apply", rig, bg_id))


func create_unreal_turntable(camera: Camera3D = null) -> Node3D:
	var script := Registry.load_script("unreal", "runtime/stage_turntable.gd")
	if script == null:
		return null
	var turntable := script.new() as Node3D
	if turntable != null and camera != null:
		turntable.set("camera", camera)
	return turntable
