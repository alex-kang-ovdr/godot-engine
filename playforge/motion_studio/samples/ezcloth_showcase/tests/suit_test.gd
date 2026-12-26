extends SceneTree
const Avatar = preload("res://demo/web_debug/nm/avatar.gd")
const Suit = preload("res://scripts/suit_tear.gd")

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, note: String) -> void:
	if not ok:
		push_error(note)
		failures += 1

func _valid_channel(arrays: Array, vertices: PackedVector3Array, armor: float) -> bool:
	var channel: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	if channel.size() != vertices.size() * 4:
		return false
	for i in vertices.size():
		var k := i * 4
		if Vector3(channel[k], channel[k + 1], channel[k + 2]) != vertices[i] or channel[k + 3] != armor:
			return false
	return true

func _run() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(0, 1.355, 3)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.96
	camera.h_offset = -0.16 * camera.size
	for role in ["eve", "tachy"]:
		var actor := Avatar.new()
		root.add_child(actor)
		if not actor.load_skin(role):
			_check(false, "Missing local skin " + role)
			actor.free()
			continue
		var body := actor.find_child(Suit.SUITS[role][0], true, false) as MeshInstance3D
		var original := body.mesh
		var suit := Suit.new()
		suit.setup(actor)
		_check(suit._material.get_shader_parameter("skin_diffuse") is Texture2D,role+" source skin albedo")
		_check(suit._material.get_shader_parameter("skin_normal") is Texture2D,role+" source skin normal")
		_check(original != body.mesh, role+" instance-local mesh")
		_check(original.get_surface_count() == body.mesh.get_surface_count(), role+" surface count")
		for side in range(1, original.get_surface_count()):
			if original.surface_get_material(side).resource_name=="MI_P_EVE_09_lace":
				_check(suit.lace!=null and body.mesh.surface_get_material(side)==suit.lace,"cuttable lace")
				continue
			var source := original.surface_get_material(side)
			if source.resource_name in ["MI_P_EVE_09_Metal01_Layered", "MI_P_EVE_09_Metal02_Layered", "MI_CH_P_EVE_10_Boost"]:
				var armor := body.mesh.surface_get_material(side) as ShaderMaterial
				_check(armor != null and armor in suit.materials and armor.shader == Suit.FABRIC and armor.get_shader_parameter("armor_override") == 1.0, role+" armor binding")
				_check(_valid_channel(body.mesh.surface_get_arrays(side), original.surface_get_arrays(side)[Mesh.ARRAY_VERTEX], 1.0), role+" armor channel")
				continue
			_check(original.surface_get_material(side) == body.mesh.surface_get_material(side), role+" other materials")
		var profile := Suit.Deform.Profile.new()
		profile.damage = false
		profile.quality = Suit.Deform.Profile.Quality.LOW
		suit.apply_deform_profile(profile)
		for target in suit.materials:
			_check(target.get_shader_parameter("deform_damage_enabled") == false and target.get_shader_parameter("deform_quality") == 0, role+" low profile")
		suit.apply_deform_profile(Suit.Deform.Profile.new())
		_check(suit._material.get_shader_parameter("deform_damage_enabled") == true and suit._material.get_shader_parameter("deform_quality") == 2, role+" restore preset")
		await process_frame
		var start := camera.unproject_position(Vector3(-0.11, 1.31, 0.13))
		var end := camera.unproject_position(Vector3(0.11, 1.11, 0.10))
		var t := Time.get_ticks_usec()
		_check(suit.preview(camera, start, end) and suit.count == 0, role+" preview")
		print("PREVIEW ", role, " usec=", Time.get_ticks_usec()-t)
		_check(suit.stroke(camera, start, end) and suit.count == 1, role+" commit")
		var first := suit._paths.slice(0, Suit.SAMPLES)
		suit._snapshot()
		var trace := suit._trace(camera,start,end)
		var arc:=0.0
		for n in range(1,trace.size()): arc+=trace[n].distance_to(trace[n-1])
		_check(absf(first[8].w/arc-0.70)<0.0001 and first[0].w==0,role+" trimmed length")
		_check(first[0].x>trace[0].x and first[8].x<trace[-1].x,role+" both ends trimmed")
		suit.cancel_preview()
		suit.preview(camera, end, start)
		suit.cancel_preview()
		_check(suit._material.get_shader_parameter("cut_count") == 1, role+" cancel preview")
		_check(not suit.stroke(camera, start, start), role+" zero stroke")
		_check(not suit.stroke(camera, Vector2.ZERO, Vector2(40, 0)), role+" miss")
		_check(suit.count == 1, role+" count preserved")
		var a := suit._body.mesh.surface_get_arrays(0)
		_check(_valid_channel(a, suit._rest, 0.0), role+" rest channel")
		_check(a[Mesh.ARRAY_BONES] == suit._bones, role+" bones")
		# Move the whole skeleton without moving its mesh instance. Moving the
		# camera with it must pick the same pattern coordinates in a new pose.
		var rig := actor.rig
		var bone := rig.get_parentless_bones()[0]
		var delta := Vector3(0.36, 0, 0)
		rig.set_bone_pose_position(bone, rig.get_bone_pose_position(bone) + delta)
		camera.position += rig.global_basis * delta
		await process_frame
		_check(suit.stroke(camera, start, end), role+" picks translated rig")
		var max_error := 0.0
		for i in Suit.SAMPLES:
			max_error = maxf(max_error, first[i].distance_to(suit._paths[Suit.SAMPLES+i]))
		print("SUIT ", role, " arc=", first[8].w, " translation_error=", max_error)
		_check(max_error < 0.002, role+" stable bind position")
		for i in range(2, Suit.MAX_CUTS):
			_check(suit.stroke(camera, end, start), role+" fill cut history")
		var saved := suit._paths
		_check(suit.preview(camera, end, start), role+" preview over oldest")
		suit.cancel_preview()
		_check(suit._material.get_shader_parameter("paths") == saved, role+" cancelled replacement")
		_check(suit.stroke(camera, end, start) and suit.count == Suit.MAX_CUTS, role+" wrap")
		_check(suit._material.get_shader_parameter("cut_count") == Suit.MAX_CUTS, role+" visible limit")
		_check(absf(suit._paths[0].x-first[8].x)<0.002 and absf(suit._paths[8].x-first[0].x)<0.002
			and suit._paths.slice(Suit.SAMPLES)==saved.slice(Suit.SAMPLES),role+" replaced oldest only")
		suit.reset()
		_check(suit.stroke(camera,start,end),role+" repair stroke")
		for step in 60: suit.advance(1.0/60)
		_check(suit.stroke(camera,end,start),role+" second stroke")
		for step in 60: suit.advance(1.0/60)
		_check(suit._closure[0]==0 and suit._closure[1]==0,role+" two second hold")
		for step in 45: suit.advance(1.0/60)
		_check(absf(suit._closure[0]-0.5)<0.0001 and suit._closure[1]==0,role+" independent repair")
		for step in 45: suit.advance(1.0/60)
		_check(suit.count==1 and suit._bounds[0].w==0 and suit._bounds[1].w>0,role+" first restored")
		for step in 60: suit.advance(1.0/60)
		_check(suit.count==0 and not suit.abdomen.node.visible,role+" restored")
		camera.position -= rig.global_basis * delta
		suit.reset()
		_check(suit.count == 0 and suit._material.get_shader_parameter("cut_count") == 0, role+" reset")
		actor.free()
	print("SUIT_TEST failures=", failures)
	quit(0 if failures == 0 else 1)
