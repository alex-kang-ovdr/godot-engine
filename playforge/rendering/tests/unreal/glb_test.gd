extends SceneTree

const Blade = preload("res://addons/playforge_material_unreal/runtime/blade_materials.gd")

var _errors := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> void:
	if not ok:
		_errors += 1
		push_error(message)

func _load_glb(path: String) -> Node:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var err := document.append_from_file(path, state)
	_check(err == OK, "GLTFDocument failed to load: " + path + " error=" + str(err))
	if err != OK:
		return null
	var scene := document.generate_scene(state)
	_check(scene != null, "GLTFDocument generated no scene: " + path)
	return scene

func _verify_character(glb_path: String, role: String) -> void:
	var scene := _load_glb(glb_path)
	if scene == null:
		return
	var found := {}
	var count := 0
	for node in scene.find_children("*", "MeshInstance3D", true, false):
		var instance := node as MeshInstance3D
		for surface in instance.mesh.get_surface_count():
			var source := instance.mesh.surface_get_material(surface) as BaseMaterial3D
			if not source:
				continue
			var original_color := source.albedo_color
			var original_map := source.albedo_texture
			var mat := Blade.create(source, role)
			if not mat:
				continue
			count += 1
			instance.set_surface_override_material(surface, mat)
			_check(instance.get_active_material(surface) == mat, "override failed")
			_check(source.albedo_color == original_color and source.albedo_texture == original_map, "source changed")
			var name := source.resource_name.to_lower()
			var sm := mat as ShaderMaterial
			if sm and sm.shader == Blade.STUDIO:
				var part: int = sm.get_shader_parameter("part")
				found[part] = true
				_check(sm.get_shader_parameter("base_map") == original_map, name + " base_map")
				_check(sm.get_shader_parameter("eve") == (role == "eve"), name + " profile")
				if "head" in name or "skin" in name:
					_check(part == 0, name)
				elif "eye" in name:
					_check(part == 2, name)
				else:
					_check(part == 3, name)
			elif sm and sm.shader == Blade.LASH:
				found["lash"] = true
				_check(is_equal_approx(sm.get_shader_parameter("lash_opacity"), 0.78), name)
			elif sm:
				var wisp := sm.next_pass as ShaderMaterial
				if "hair_new2" in name:
					found["wisp"] = true
					_check(wisp == null and sm.get_shader_parameter("is_wisp_only") == 1.0, name)
					wisp = sm
				elif "bangs" in name:
					found["bangs"] = true
					_check(sm.shader == Blade.BANGS and sm.get_shader_parameter("bangs_opacity") == 1.0, name)
					_check(sm.get_shader_parameter("tip_softness") == 0.0, name)
				else:
					found["core"] = true
					_check(sm.shader == Blade.CORE, name)
				_check(wisp != null and wisp.shader == Blade.WISP, name + " fringe")
				if wisp:
					_check(wisp.get_shader_parameter("albedo_tex") == original_map, name)
					_check(wisp.get_shader_parameter("wisp_opacity") == 1.0 and wisp.get_shader_parameter("wisp_softness") == 1.0, name)
			elif "plastic" in name:
				found["plastic"] = true
				_check(is_equal_approx((mat as BaseMaterial3D).albedo_color.a, 0.16), "cape alpha")
	for key in [0, 2, 3, "core", "bangs", "lash", "plastic" if role == "eve" else "wisp"]:
		_check(found.has(key), "%s missing %s" % [role, key])
	print(role, " converted=", count, " categories=", found.keys())
	scene.free()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Pass the directory containing eve.glb and tachy.glb after --")
		quit(1)
		return
	for shader in [Blade.STUDIO, Blade.CORE, Blade.WISP, Blade.BANGS, Blade.LASH]:
		_check(not shader.get_shader_uniform_list().is_empty(), shader.resource_path)
	for role in ["eve", "tachy"]:
		_verify_character(args[0].path_join(role + ".glb"), role)
	_check(Blade.create(StandardMaterial3D.new(), "eve") == null, "unknown material")
	print("GLB errors=", _errors)
	quit(1 if _errors > 0 else 0)
