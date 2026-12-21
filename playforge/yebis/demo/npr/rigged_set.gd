extends RefCounted
## Source parts in each pack use the same joint order and bind frame.
var alternate := false:
	set(value):
		alternate = value
		if is_instance_valid(rig):
			for key in variants:
				variants[key].visible = key.ends_with("_b") == value
var variants := {}
var colors := {}
var permanent := []
var rig: Skeleton3D
var actor: Node3D
var phase := 0.0
var drop_angle := 0.0
var folder := ""
var textures := {}
var parts := []

func available() -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return false
	for key in parts:
		if not FileAccess.file_exists(folder + key + ".glb"):
			return false
	for key in textures.values():
		if not FileAccess.file_exists(folder + key + ".png"):
			return false
	return true

func begin(lab) -> void:
	actor = Node3D.new()
	lab.subject.add_child(actor)
	rig = null
	phase = 0.0
	variants.clear()

func paint(lab, item: MeshInstance3D, key: String) -> void:
	for surface in item.mesh.get_surface_count():
		var original := item.mesh.surface_get_material(surface)
		var slot := original.resource_name if original else ""
		if not textures.has(slot):
			push_error("Unmapped material " + slot + " in " + key)
			continue
		var tex: Texture2D = lab.local._tex(ProjectSettings.globalize_path(folder + textures[slot] + ".png"))
		var mat: Material = lab._material(1,colors.get(slot,Color.WHITE),0.75,0.0)
		if mat is StandardMaterial3D:
			mat.albedo_texture = tex
		else:
			mat.set_shader_parameter("albedo_tex",tex)
		item.set_surface_override_material(surface,mat)

func attach(lab, key: String) -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(folder + key + ".glb"),state) != OK:
		push_error("Could not open " + key)
		return
	var scene := doc.generate_scene(state)
	var skeletons := scene.find_children("*","Skeleton3D",true,false)
	var meshes := scene.find_children("*","MeshInstance3D",true,false)
	if skeletons.size() != 1 or meshes.size() != 1:
		push_error("Expected a single skinned part: " + key)
		scene.free()
		return
	var source := skeletons[0] as Skeleton3D
	var item := meshes[0] as MeshInstance3D
	item.owner = null
	source.owner = null
	if not rig:
		rig = source
		rig.get_parent().remove_child(rig)
		actor.add_child(rig)
	else:
		if source.get_bone_count() != rig.get_bone_count():
			push_error("Joint count differs for " + key)
			scene.free()
			return
		for bone in rig.get_bone_count():
			if source.get_bone_name(bone) != rig.get_bone_name(bone) or source.get_bone_parent(bone) != rig.get_bone_parent(bone):
				push_error("Joint order differs for " + key)
				scene.free()
				return
		item.get_parent().remove_child(item)
		rig.add_child(item)
	item.name = key
	item.skeleton = item.get_path_to(rig)
	paint(lab,item,key)
	register_part(key,item)
	scene.free()

func register_part(key: String, item: MeshInstance3D) -> void:
	if key not in permanent:
		variants[key] = item
		item.visible = key.ends_with("_b") == alternate

func advance(delta: float) -> void:
	if not is_instance_valid(rig):
		return
	phase += delta
	for side in ["l","r"]:
		var i := rig.find_bone("upperarm_" + side)
		if i < 0:
			continue
		var rest := rig.get_bone_global_rest(i)
		var angle := drop_angle + 0.12 * sin(phase * 1.8)
		rest.basis = Basis(Vector3.BACK,angle if side == "r" else -angle) * rest.basis
		rig.set_bone_global_pose(i,rest)
