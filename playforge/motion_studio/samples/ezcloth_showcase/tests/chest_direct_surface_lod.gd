extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
const LODS := [0, 1, 2]

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["eve", "tachy"]:
		lab.load_actor(role)
		var rig = lab.actor.rig
		var initial_bones: int = rig.get_bone_count()
		var skin: Skin = lab.suit._body.skin
		for level in LODS:
			if not lab._replace_chest("D", 7, level):
				push_error("Could not bind direct chest surface %s LOD%d" % [role, level])
				quit(1)
				return
			assert(lab.chest_mode == "D" and lab.dynamics.direct_surface)
			assert(rig.get_bone_count() == initial_bones)
			assert(lab.suit._body.skin == skin)
			assert(lab.suit.smooth_surface == (not lab.suit._surface_frames.is_empty()))
			assert(lab.suit._material.get_shader_parameter("surface_smooth") == lab.suit.smooth_surface)
			assert(lab.suit._material.get_shader_parameter("surface_lod") == level)
			for frame in 4:
				lab._step_chest(1.0 / 60.0, true)
			assert(lab.dynamics.render_deltas.size() == 224)
			assert(lab.suit._material.get_shader_parameter("surface_motion").size() == 224)
			assert(lab.suit._material.get_shader_parameter("surface_stride") == lab.dynamics.columns)
			assert(_check_links(lab, level))
			print("PASS direct surface ", role, " LOD", level)
	lab.free()
	quit()

func _check_links(lab, lod: int) -> bool:
	var mesh: ArrayMesh = lab.suit._body.mesh
	var mapped := 0
	var moved := false
	for surface in mesh.get_surface_count():
		var mat = mesh.surface_get_material(surface)
		if mat != lab.suit._material and mat != lab.suit.lace: continue
		var arrays := mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var links: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
		if links.size() != vertices.size() * 4: return false
		for i in vertices.size():
			if links[i * 4 + 3] <= 0.0: continue
			mapped += 1
			var code := int(links[i * 4 + lod])
			var k := code >> 17
			var half_count: int = lab.dynamics.rest.size()
			var first := half_count if vertices[i].x < 0.0 else 0
			if k < first or k + lab.dynamics.columns + 1 >= first + half_count or (k - first) % lab.dynamics.columns == lab.dynamics.columns - 1: return false
			var step := 1
			if code & 65536:
				k += lab.dynamics.columns + 1
				step = -1
			var u := float((code >> 8) & 255) / 255.0
			var v := float(code & 255) / 255.0
			if u + v > 1.00001: return false
			var motion: PackedVector3Array = mat.get_shader_parameter("surface_motion")
			if motion.size() != 224: return false
			var gain := links[i * 4 + 3]
			var diff := gain * (motion[k] * (1.0 - u - v) + motion[k + step] * u + motion[k + step * lab.dynamics.columns] * v)
			if not diff.is_finite(): return false
			if diff.length() > 0.00001: moved = true
	return mapped == lab.suit.mapped_vertices and moved
