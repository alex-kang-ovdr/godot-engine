extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["eve","tachy"]:
		lab.load_actor(role)
		var count: int = lab.actor.rig.get_bone_count()
		var skin: Skin = lab.suit._body.skin
		for level in [0,1,2,0]:
			assert(lab.set_chest_mode("E"))
			assert(lab.set_lod_level(level))
			assert(lab.chest_mode == "E")
			var d = lab.dynamics
			for row in d.rows:
				var edge: int = (row+1)*d.columns-1
				assert(edge in d.surface_pins)
				var anchor: Vector3 = d.rest[edge]
				assert(anchor.x > d.rest[edge-1].x)
				if row > 0:
					assert(absf(anchor.z-d.rest[edge-d.columns].z) < 0.010)
			var m = lab.suit.bone_map
			assert(m.children.size() == [45,20,8][level] and m.children.size() < m.quad_count)
			assert(lab.actor.rig.get_bone_count() == count+45)
			for i in 20: lab._physics_process(1.0/60)
			var moving := 0
			for id in m.children:
				var q: Quaternion = lab.actor.rig.get_bone_pose_rotation(id)
				assert(q.is_normalized())
				if q.get_angle() > 0.0001: moving += 1
			assert(moving > 0)
			print("PASS E ",role," lod=",level," rotating=",moving," bones=",m.children.size())
			assert(lab.set_chest_mode("D"))
			lab._physics_process(1.0/60)
			assert(lab.suit._body.skin == skin and lab.suit.bone_map == null)
			assert(lab.suit._material.get_shader_parameter("surface_smooth"))
	lab.free()
	quit()
