extends Node
## Applies instance-local surface overrides. Use one binder per character.

const Library := preload("material_library.gd")
const Blade := preload("blade_materials.gd")

enum Profile { MANIFEST, EVE, TACHY }
enum View { LIT, ALBEDO, LIGHTING, DETAIL }

@export var profile := Profile.MANIFEST
@export var target := NodePath("..")
@export_file("*.json") var manifest_path := ""
@export var preset_id := ""
@export_dir var texture_dir := ""
@export var apply_on_ready := true
@export var view := View.LIT:
	set(value):
		view = value
		for slot in _slots:
			_set_view(slot.material)
@export_group("Eve and Tachy")
@export var studio := true
@export var translucent := true
@export_range(0.0, 1.0) var cape_opacity := 0.16
@export var hair_options: Dictionary = {}

var last_error := ""
var _slots: Array[Dictionary] = []


func _ready() -> void:
	if apply_on_ready and apply() == 0:
		push_warning("Unreal Material: " + last_error)


func _exit_tree() -> void:
	restore()


func _set_view(material: Material) -> void:
	while material is ShaderMaterial:
		material.set_shader_parameter("debug_view_mode", view)
		material = material.next_pass


func _section(instance: MeshInstance3D, index: int, source: Material, library: RefCounted) -> Material:
	if source and not source.resource_name.is_empty():
		var named: Material = library.get_material(source.resource_name)
		if named:
			return named
	if instance.mesh is ArrayMesh:
		var surface_name := (instance.mesh as ArrayMesh).surface_get_name(index)
		if not surface_name.is_empty():
			var section: Material = library.get_material(surface_name)
			if section:
				return section
	if instance.mesh.get_surface_count() == 1:
		return library.get_material(str(instance.name))
	return null


## Build replacements before removing the old set so a broken reload is harmless.
func apply() -> int:
	last_error = ""
	var root := get_node_or_null(target)
	if root == null:
		last_error = "Missing target: " + str(target)
		return 0
	var library := Library.new()
	if profile == Profile.MANIFEST:
		var loaded := false
		if not preset_id.is_empty():
			var resolved_dir := texture_dir if not texture_dir.is_empty() else manifest_path.get_base_dir()
			loaded = library.load_preset(preset_id, resolved_dir)
		else:
			loaded = library.load_from_manifest(manifest_path)
		if not loaded:
			last_error = library.last_error
			return 0
	var options := hair_options.duplicate()
	options.merge({"studio": studio, "translucent": translucent, "cape_opacity": cape_opacity}, true)
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.push_front(root)
	var pending: Array[Dictionary] = []
	for mesh_node in meshes:
		var instance := mesh_node as MeshInstance3D
		if not instance.mesh or instance.material_override:
			continue
		for index in instance.mesh.get_surface_count():
			var source := instance.mesh.surface_get_material(index)
			var material: Material
			if profile == Profile.MANIFEST:
				material = _section(instance, index, source, library)
			elif source is BaseMaterial3D:
				material = Blade.create(source, "eve" if profile == Profile.EVE else "tachy", options)
			if material:
				_set_view(material)
				pending.append({"instance": instance, "mesh": instance.mesh, "index": index, "material": material})
	if pending.is_empty():
		last_error = "No matching surfaces under " + str(root.name)
		return 0
	restore()
	for slot in pending:
		slot.previous = slot.instance.get_surface_override_material(slot.index)
		slot.instance.set_surface_override_material(slot.index, slot.material)
	_slots = pending
	return _slots.size()


## Respect a later override installed by the host or a replacement mesh.
func restore() -> void:
	for slot in _slots:
		if not is_instance_valid(slot.instance):
			continue
		var instance: MeshInstance3D = slot.instance
		if instance.mesh != slot.mesh:
			continue
		if slot.index < instance.mesh.get_surface_count() and instance.get_surface_override_material(slot.index) == slot.material:
			instance.set_surface_override_material(slot.index, slot.previous)
	_slots.clear()
