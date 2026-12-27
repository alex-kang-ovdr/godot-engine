extends SceneTree

const Binder := preload("res://addons/playforge_material_unreal/runtime/material_binder.gd")
const Blade := preload("res://addons/playforge_material_unreal/runtime/blade_materials.gd")
var errors := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1


func _init() -> void:
	run.call_deferred()


func run() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var actor := MeshInstance3D.new()
	var clone := MeshInstance3D.new()
	var source := StandardMaterial3D.new()
	source.resource_name = "MI_EVE_HR_01_Bangs"
	source.albedo_texture = ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))
	var quad := QuadMesh.new()
	quad.material = source
	actor.mesh = quad
	clone.mesh = quad
	host.add_child(actor)
	host.add_child(clone)
	var previous := StandardMaterial3D.new()
	actor.set_surface_override_material(0, previous)
	var binder := Binder.new()
	binder.apply_on_ready = false
	binder.profile = Binder.Profile.EVE
	binder.hair_options = {"bangs_opacity": 0.73, "wisp_softness": 1.2}
	actor.add_child(binder)
	check(binder.apply() == 1, binder.last_error)
	var bangs := actor.get_active_material(0) as ShaderMaterial
	check(bangs != null and bangs.shader == Blade.BANGS, "bangs override")
	if bangs and bangs.next_pass:
		var wisp := bangs.next_pass as ShaderMaterial
		binder.view = Binder.View.LIGHTING
		check(bangs.get_shader_parameter("debug_view_mode") == 2 and wisp.get_shader_parameter("debug_view_mode") == 2, "both passes")
		check(is_equal_approx(bangs.get_shader_parameter("bangs_opacity"), 0.73), "manual opacity")
		check(is_equal_approx(wisp.get_shader_parameter("wisp_softness"), 1.2), "manual softness")
	else:
		check(false, "missing fringe")
	check(clone.get_active_material(0) == source, "shared mesh changed")
	binder.translucent = false
	check(binder.apply() == 1 and actor.get_active_material(0).next_pass == null, "opaque mode")
	binder.restore()
	check(actor.get_active_material(0) == previous, "restore preceding override")
	binder.profile = Binder.Profile.MANIFEST
	binder.manifest_path = "user://unreal_material_binding.json"
	var file := FileAccess.open(binder.manifest_path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"materials": {source.resource_name: {"shader": "skin"}}}))
	file.close()
	check(binder.apply() == 1, binder.last_error)
	var applied := actor.get_active_material(0)
	DirAccess.remove_absolute(binder.manifest_path)
	check(binder.apply() == 0 and actor.get_active_material(0) == applied, "failed reload changed instance")
	var newer := StandardMaterial3D.new()
	actor.set_surface_override_material(0, newer)
	binder.restore()
	check(actor.get_active_material(0) == newer, "lost host override")
	binder.profile = Binder.Profile.TACHY
	binder.target = NodePath("../..")
	check(binder.apply() == 2, "descendant binding")
	clone.free()
	binder.free()
	check(actor.get_active_material(0) == newer, "exit restore")
	host.free()
	print("Binder errors=", errors)
	quit(1 if errors else 0)
