extends SceneTree
const Contacts = preload("res://scripts/part_contacts.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["eve","tachy","shogun"]:
		if role == "shogun":
			var path := OS.get_environment("SHOGUN_PCK")
			if path.is_empty(): path = "res://local/cutting-web/assets/shogun.pck"
			assert(ProjectSettings.load_resource_pack(path))
		lab.load_actor(role)
		var g = lab.sim_graphs
		g.overlay = true
		g.part_view = 3
		for part in g.labels:
			g.part = part
			lab._set_view_mode(1)
			lab.pose(1.0/60)
			if role != "shogun":
				var ids := Contacts.selection(lab,part,false)
				assert(not ids.is_empty())
				assert(lab.chest_debug.solids.visible)
				if part == "chest":
					var debug = lab.chest_debug
					var palm := 20
					var original := Contacts.vcp_selection(lab,part).has(palm)
					for step in 3:
						var was_active := palm in Contacts.selection(lab,part,false)
						var was_virtual := palm in Contacts.vcp_selection(lab,part)
						assert(Contacts.cycle(lab,part,false,palm))
						lab._focus_contacts(true)
						assert((palm in Contacts.selection(lab,part,false)) == (not was_virtual))
						assert((palm in Contacts.vcp_selection(lab,part)) == (was_active and not was_virtual))
					assert(original == Contacts.vcp_selection(lab,part).has(palm))
					var before := Contacts.vcp_selection(lab,part).has(palm)
					assert(debug.solids.get_child(palm).material_override == (debug._virtual if before else debug._active))
					assert(Contacts.toggle(lab,part,false,palm,true))
					lab._focus_contacts(true)
					assert(debug.solids.get_child(palm).material_override == (debug._active if before else debug._virtual))
					assert(g.change(lab,"ez_virtual_collision_mode_set",{"part":part,"value":2}))
					lab._focus_contacts(true)
					assert(debug._vcp_ids.is_empty() and debug.solids.get_child(palm).material_override == debug._active)
					assert(g.change(lab,"ez_virtual_collision_mode_set",{"part":part,"value":-1}))
					assert(Contacts.toggle(lab,part,false,palm,true))
					lab._focus_contacts(true)
				var id: int = ids[0]
				var screen: Vector2 = lab.camera.unproject_position(lab.chest_debug.solids.get_child(id).global_position)
				var picked: int = lab.chest_debug.pick(lab.camera,screen)
				assert(picked >= 0)
				var original_color = lab.chest_debug.solids.get_child(picked).material_override
				for step in 3:
					var previous = lab.chest_debug.solids.get_child(picked).material_override
					assert(lab.toggle_contact(screen))
					assert(lab.chest_debug.solids.get_child(picked).material_override != previous)
				assert(lab.chest_debug.solids.get_child(picked).material_override == original_color)
				assert(Contacts.toggle(lab,part,false,id))
				assert(id not in Contacts.selection(lab,part,false))
				lab._focus_contacts(true)
				assert(lab.chest_debug.solids.get_child(id).material_override == lab.chest_debug._inactive)
				if part == "chest":
					assert(id in Contacts.selection(lab,part,true))
					assert(Contacts.toggle(lab,part,true,1))
					assert(1 in Contacts.selection(lab,part,false))
					assert(lab.dynamics.bone_solver.get_collision_set() != lab.dynamics.patches[0].solver.get_collision_set())
				lab._physics_process(1.0/60)
				assert(Contacts.toggle(lab,part,false,id))
				assert(id in Contacts.selection(lab,part,false))
			assert(not g.change(lab,"contact_graph",{"part":part,"contact":{"radius":[0,1,2,3],"use":[0,0.2,1,1]}}))
			for spring in ["standard","stretch","bend","ref","volume"]:
				var cmd: String = "ez_" + spring + "_iterations_set"
				assert(not g.change(lab,cmd,{"part":part,"value":4}))
				for passes in [0,1,2,3]:
					assert(g.change(lab,cmd,{"part":part,"value":passes}))
					assert(g.data[part][spring+"_enabled"] == (passes > 0))
					if passes: assert(g.data[part][spring+"_iterations"] == passes)
			assert(not g.change(lab,"ez_standard_iterations_set",{"part":part,"value":9}))
			assert(g.change(lab,"ez_standard_iterations_set",{"part":part,"value":3}))
			assert(g.change(lab,"ez_volume_iterations_set",{"part":part,"value":2}))
			var curve := {"radius":[0.0,1.0,2.0,3.0],"use":[0.0,0.0,1.0,1.0]}
			assert(g.change(lab,"contact_graph",{"part":part,"contact":curve}))
			lab._physics_process(1.0/60)
			var fine: Dictionary = g.contact_graph(lab,part).duplicate(true)
			var n: int = fine.depth.size()
			assert(n > 1 and n == fine.radius.size() and fine.use.size() == 4 and fine.useDepth.size() == 4)
			fine.useDepth = [0.0,0.2,0.6,1.0]
			assert(g._contact_value(fine,0.35,true) == 0 and g._contact_value(fine,0.45,true) == 1)
			print("DEPTH ",role," ",part," ",n)
			if part == "tie": assert(n == lab.tie.BANDS+1)
			fine.radius[n-1] = 2.75
			assert(g.change(lab,"contact_graph",{"part":part,"contact":fine}))
			lab._physics_process(1.0/60)
			assert(is_equal_approx(g.contact_graph(lab,part).radius[-1],2.75))
			var cloth
			if role == "shogun":
				for panel in lab.actor.armor.panels:
					if panel.kind == part:
						cloth = panel.cloth
						break
			elif part == "tie": cloth = lab.tie.ten
			elif part == "chest": cloth = lab.dynamics.patches[0]
			else:
				for r in lab.actor.hair.ten.ribbons:
					if (r.zone == lab.actor.hair.Zone.FRONT_BANG) == (part == "fringe"):
						cloth = r.cloth
						break
			if cloth:
				assert(cloth.settings.standardIterations == 3 and cloth.settings.volumeIterations == 2)
				assert(cloth.settings.stretchIterations == 3 and cloth.settings.distanceIterations == 3 and cloth.settings.bendIterations == 3)
				assert(cloth.settings.collisionMask.size() == cloth.points.size())
				assert(Array(cloth.settings.collisionRadiiCm).max() > 0.0)
				assert(Array(cloth.settings.collisionMask).min() == 0.0)
				assert(Array(cloth.settings.collisionMask).max() == 1.0)
			print("PASS contact ",role," ",part," spheres=",lab.cloth_view.range_count)
		var json: String = g.profile_json()
		g.start(lab)
		g.restore(lab,json)
		lab._physics_process(1.0/60)
		assert(not g.dirty)
		if role != "shogun":
			assert(1 not in Contacts.selection(lab,"chest",true))
			assert(1 in Contacts.selection(lab,"chest",false))
			assert(lab.dynamics.contacts.sets.has("bone"))
		assert(JSON.parse_string(g.profile_json()) == JSON.parse_string(json))
	lab.free()
	quit()
