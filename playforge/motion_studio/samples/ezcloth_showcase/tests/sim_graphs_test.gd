extends SceneTree

func _initialize() -> void:
	run.call_deferred()

# Base edits must leave Standard links and the independent bend profile intact.
func check_spring_depth() -> void:
	var panels = preload("res://demo/web_debug/shogun_panels.gd").new()
	var cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd").new()
	var rest := PackedVector3Array()
	var weights := PackedFloat32Array()
	for row in 5:
		for x in 3:
			rest.append(Vector3(0.04*x, -0.04*row, 0))
			weights.append(1.0 if row == 4 else 0.0)
	var bend_count := -1
	var bend_pts := [{"x":0.0,"y":1.0},{"x":0.5,"y":0.0},{"x":1.0,"y":0.0}]
	for reverse in [false,true]:
		var pts := [{"x":0.0,"y":1.0},{"x":0.5,"y":0.0},{"x":1.0,"y":0.0}]
		if reverse:
			pts[0].y = 0.0
			pts[2].y = 1.0
		panels.graph_overrides.hair = {"base":{"points":pts},"bend":{"points":bend_pts}}
		var config := {"enableStandard":true,"enableBend":true,"enableStretch":false}
		panels._spring_samples(config,"hair",4,{})
		assert(cloth.configure(rest,cloth.grid_indices(3,5),weights,config))
		var counts: Dictionary = cloth.read_spring_counts()
		print("DEPTH tip=",reverse," standard=",counts.standard," bend=",counts.bend)
		assert(counts.standard == 7 and counts.bend == 0)
		if bend_count < 0: bend_count = counts.bend
		else: assert(counts.bend == bend_count)
		assert(not config.has("standardScaleSamples"))

func cloths_for(lab, role: String, id: String) -> Array:
	var cloths := []
	if role == "shogun":
		for panel in lab.actor.armor.panels:
			if panel.kind == id: cloths.append(panel.cloth)
	elif id in ["hair","fringe"]:
		for ribbon in lab.actor.hair.ten.ribbons:
			if lab.sim_graphs.hair_part(ribbon.zone,lab.actor.hair.Zone.FRONT_BANG,id):
				cloths.append(ribbon.cloth)
	else:
		cloths.append(lab.tie.ten)
	return cloths

func solvers_for(lab, role: String, id: String) -> Array:
	var solvers := []
	for cloth in cloths_for(lab,role,id): solvers.append(cloth.solver)
	return solvers

func check_distance_strength() -> void:
	var cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd").new()
	var rest := PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.DOWN,Vector3(1,-1,0)])
	var cfg := {"sourceMotion":true,"independentPins":true,"constraintProfile":{
		"links":PackedFloat32Array(),"radialMask":PackedFloat32Array([0,0,0.5,0])}}
	assert(cloth.configure(rest,cloth.grid_indices(2,2),PackedFloat32Array([0,0,1,1]),cfg))
	var solver = cloth.solver
	assert(solver.set_projection_limits(PackedInt32Array([2,3]),PackedFloat32Array([0.25,0.25]),
		PackedVector4Array([Vector4(0,0,1,0),Vector4(0,0,1,0)])))
	solver.advance(rest,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,true)
	var pose := rest.duplicate()
	pose[2].x += 0.75
	pose[3].x += 0.75
	var out: PackedVector3Array = solver.finish_projection(pose,PackedInt32Array([0,1,2,3]))
	assert(is_equal_approx(out[2].x,0.50) and is_equal_approx(out[3].x,1.75))
	assert(solver.read_reference_spheres().size() == 1)
	print("PASS Distance half strength and Free")
	for enabled in [true,false]:
		cfg.enableMinNormal = enabled
		cfg.minNormalSlackCm = 6.5
		assert(cloth.configure(rest,cloth.grid_indices(2,2),PackedFloat32Array([0,0,1,1]),cfg))
		solver = cloth.solver
		assert(solver.set_projection_limits(PackedInt32Array([2,3]),PackedFloat32Array([0.25,0.25]),
			PackedVector4Array([Vector4(0,0,1,0),Vector4(0,0,1,0)])))
		solver.advance(rest,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,true)
		pose[3].z = -0.12
		out = solver.finish_projection(pose,PackedInt32Array([0,1,2,3]))
		assert(is_equal_approx(out[2].x,0.50))
		assert(is_equal_approx(out[3].z,-0.065 if enabled else -0.12))
		assert(solver.read_constraint_lines(2).is_empty() == (not enabled))
	print("PASS Min Normal 6.5cm / OFF, independent radial travel")

func check_ref_switch() -> void:
	var cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd").new()
	var rest := PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.DOWN,Vector3(1,-1,0)])
	var moved := rest.duplicate()
	for i in moved.size(): moved[i].x += 0.04
	var cfg := {"enableReferencePose":false,"independentPins":true,"enableStandard":false,
		"enableStretch":false,"enableBend":false,"stiffness":1.0,"maxTravelCm":0.1}
	assert(cloth.configure(rest,cloth.grid_indices(2,2),PackedFloat32Array([0,0,0.5,1]),cfg))
	var solver = cloth.solver
	solver.advance(rest,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,true)
	var pos: PackedVector3Array = solver.advance(moved,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,false)
	assert(pos[0].is_equal_approx(moved[0]))
	for i in [2,3]: assert(pos[i].is_equal_approx(rest[i]))
	assert(solver.read_spring_counts().reference_pose == 0)
	assert(solver.read_reference_spheres().is_empty())
	print("PASS Ref Pos OFF skips attraction and travel, keeps pins")

func run() -> void:
	check_virtual_collision_mode()
	check_ref_switch()
	var ramp := {"reference_pose":{"points":[{"x":0,"y":0},{"x":0.5,"y":0.5},{"x":1,"y":1}]}}
	for y in [0.0, 0.5, 1.0]:
		assert(is_equal_approx(preload("res://scripts/sim_graphs.gd").travel_cm(ramp,y,-1.0), y * 10.0))
	check_distance_strength()
	check_spring_depth()
	var pack := OS.get_environment("SHOGUN_PCK")
	if not pack.is_empty() and not ProjectSettings.load_resource_pack(pack, false):
		quit(1)

	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var roles := ["tachy", "eve"]
	if not pack.is_empty(): roles.append("shogun")
	for role in roles:
		lab.load_actor(role)
		lab._set_view_mode(1)
		var g = lab.sim_graphs
		for id in g.labels:
			var baseline := 0.0 if id == "chest" else 1.0
			assert(g.data[id].wind_scale == baseline)
			assert(not g.change(lab,"ez_wind_scale_set",{"part":id,"value":2.01}))
			assert(g.change(lab,"ez_wind_scale_set",{"part":id,"value":0.35}))
			lab._physics_process(1.0/60)
			if role == "shogun" and id == "chest":
				for patch in lab.actor.chest_cloth.patches: assert(is_equal_approx(patch.solver.wind_scale,0.35))
			elif role == "shogun":
				assert(lab.actor.armor.graph_overrides[id].wind_scale == 0.35)
			elif id == "chest":
				assert(is_equal_approx(lab.dynamics.bone_solver.wind_scale,0.35))
				assert(is_equal_approx(lab.dynamics.patches[0].solver.wind_scale,0.35))
			elif id == "tie":
				assert(is_equal_approx(lab.tie.ten.solver.wind_scale,0.35))
			else:
				for ribbon in lab.actor.hair.ten.ribbons:
					var selected: bool = g.hair_part(ribbon.zone,lab.actor.hair.Zone.FRONT_BANG,id)
					assert(is_equal_approx(ribbon.cloth.solver.wind_scale,0.35 if selected else 1.0))
			var saved_wind: String = g.profile_json()
			assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"wind_scale"}))
			assert(g.data[id].wind_scale == baseline)
			g.restore(lab,saved_wind)
			assert(is_equal_approx(g.data[id].wind_scale,0.35))
			assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"wind_scale"}))
			if role == "shogun" and id == "chest":
				for patch in lab.actor.chest_cloth.patches: assert(patch.solver.wind_scale == 0)
			elif id == "chest":
				assert(lab.dynamics.bone_solver.wind_scale == 0 and lab.dynamics.patches[0].solver.wind_scale == 0)
		g.mark_saved()
		print("PASS wind scales ",role)
		assert(g.labels.has("fringe") == (role == "eve"))
		assert(g.labels.has("hair") and g.labels.has("tie") == (role == "eve"))
		assert(not g.change(lab, "ez_curve_set", {"part":"hair","graph":"base","curve":{"points":[]}}))
		if role == "eve":
			# Metre-scale profiles must cook the backing and solve in the same units.
			for key in ["volume","stretch","ref","bend"]:
				assert(g.change(lab,"ez_"+key+"_enabled_set",{"part":"tie","value":key=="volume"}))
				for tick in 90:
					lab._physics_process(1.0/60)
					assert(lab.tie.ten != null)
				var stats: Dictionary = lab.tie.ten.solver.get_soft_body_stats()
				assert(stats.regions == 1 and stats.volumeError < 0.95)
			assert(g.change(lab,"ez_curve_reset",{"part":"tie","graph":"all"}))
			lab._physics_process(1.0/60)
			assert(lab.tie.ten.solver.get_soft_body_stats().regions == 0)
		assert(g.labels.has("chest"))
		for id in g.labels:
			assert(not g.dirty)
			if id == "chest" and role == "shogun":
				var chest = lab.actor.chest_cloth
				assert(chest.patches.size() == 2)
				for patch in chest.patches: assert(patch.points.size() == 56)
				assert(g.change(lab,"ez_curve_select",{"part":id,"activeGraph":"base"}))
				g.overlay = true
				assert(g.change(lab,"ez_standard_set",{"part":id,"value":0.31}))
				assert(g.change(lab,"ez_volume_enabled_set",{"part":id,"value":true}))
				for key in ["base","reference_pose","bend"]:
					var curve := {"points":[{"x":0,"y":0.8},{"x":0.5,"y":0.45},{"x":1,"y":0.2}]}
					assert(g.change(lab,"ez_curve_set",{"part":id,"graph":key,"activeGraph":key,"curve":curve}))
					lab._physics_process(1.0/60)
					assert(chest.curves.has(key))
				for patch in chest.patches: assert(patch.solver.get_soft_body_stats().regions == 1)
				var saved := str(g.profile_json())
				assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"all"}))
				g.restore(lab,saved)
				for patch in chest.patches: assert(is_equal_approx(patch.settings.standardStiffness,0.31))
				assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"all"}))
				g.mark_saved()
				print("PASS Shogun chest graphs")
				continue
			if id == "chest":
				var original_solver: RefCounted = lab.dynamics.bone_solver
				var original_patch: RefCounted = lab.dynamics.patches[0]
				assert(not g.tune_bones(lab,{"enabled":1}))
				lab.dynamics.gravity_vector = Vector3.RIGHT
				var moving := 0.0
				for tick in 24:
					lab._physics_process(1.0/60)
					moving = maxf(moving,lab.dynamics.offsets[0].length())
				assert(moving > 0.0001)
				assert(g.tune_bones(lab,{"enabled":false}))
				var surface_motion := 0.0
				var reset_id := -1
				for tick in 12:
					lab._physics_process(1.0/60)
					# Bone pass-through must preserve the particle solver history.
					if tick == 0: reset_id = original_solver.get_reset_id()
					assert(original_solver.get_reset_id() == reset_id)
					for side in 2:
						assert(lab.dynamics.offsets[side].is_zero_approx())
						assert(lab.dynamics.rig.get_bone_pose(lab.dynamics.tips[side]).is_equal_approx(lab.dynamics.base[side]))
					for delta in lab.dynamics.render_deltas: surface_motion = maxf(surface_motion,delta.length())
				assert(surface_motion > 0.000001)
				assert(g.tune_bones(lab,{"enabled":true,"stiffness":0.08}))
				assert(original_solver == lab.dynamics.bone_solver and original_patch == lab.dynamics.patches[0])
				for tick in 12: lab._physics_process(1.0/60)
				assert(lab.dynamics.offsets[0].length() > 0.0001)
				print("PASS bone toggle ",role," enabled_mm=",moving*1000," disabled_mm=0 surface_mm=",surface_motion*1000)
				lab.dynamics.gravity_vector = Vector3.DOWN
				assert(not g.tune_bones(lab,{"soft_mm":34}))
				assert(g.tune_bones(lab,{"stiffness":0.067,"sync":0.55}))
				# Pre-removal profiles must not silently switch the active reference.
				g.restore(lab,JSON.stringify({"chest":{"reference_mode":"rest","standard":0.17}}))
				assert(lab.dynamics.reference_mode == "skinned")
				assert(not g.change(lab,"ez_reference_mode_set",{"part":"chest","value":"rest"}))
				assert(not g.profile_json().contains("reference_mode"))
				assert(not g.data.chest.use_rest_pos)
				assert(g.change(lab,"ez_use_rest_pos_set",{"part":id,"value":true}))
				assert(lab.dynamics.reference_mode == "rest" and g.data.chest.ref_enabled)
				var rest_saved: String = g.profile_json()
				assert(g.change(lab,"ez_use_rest_pos_set",{"part":id,"value":false}))
				assert(lab.dynamics.reference_mode == "skinned")
				g.restore(lab,rest_saved)
				assert(lab.dynamics.reference_mode == "rest")
				assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"base"}))
				assert(lab.dynamics.reference_mode == "skinned" and not g.data.chest.use_rest_pos)
				assert(is_equal_approx(g.data.chest.standard,0.17))
				var bone_saved: String = g.profile_json()
				assert(g.tune_bones(lab,{}))
				g.restore(lab,bone_saved)
				assert(is_equal_approx(lab.dynamics.bone_options.stiffness,0.067))
				assert(g.change(lab,"ez_standard_set",{"part":id,"value":0.17}))
				assert(g.change(lab,"ez_stretch_enabled_set",{"part":id,"value":true}))
				assert(g.change(lab,"ez_fixed_pct_set",{"part":id,"value":50}))
				var chest_ramp := {"points":[{"x":0,"y":0.1},{"x":0.5,"y":0.4},{"x":1,"y":0.8}]}
				for key in ["base","reference_pose","bend"]:
					assert(g.change(lab,"ez_curve_set",{"part":id,"graph":key,"activeGraph":key,"curve":chest_ramp}))
				for chest_mode in ["C","D"]:
					assert(lab.set_chest_mode(chest_mode))
					for chest_lod in [1,0]:
						assert(lab.set_lod_level(chest_lod))
						for chest_tick in 4: lab._physics_process(1.0/60)
						var expected_vcp: String = ["centroid","centroid","off"][chest_lod]
						assert(lab.dynamics.patches[0].settings.virtualCollisionMode == expected_vcp)
						for ribbon in lab.actor.hair.ten.ribbons:
							assert(ribbon.cloth.settings.virtualCollisionMode == expected_vcp)
						if role == "eve": assert(lab.tie.ten.settings.virtualCollisionMode == expected_vcp)
						assert(is_equal_approx(lab.dynamics.bone_options.sync,0.55))
						var chest_patch = lab.dynamics.patches[0]
						assert(is_equal_approx(chest_patch.settings.standardStiffness,0.17))
						assert(chest_patch.settings.enableStretch and chest_patch.solver.get_soft_body_stats().regions == 2)
						assert(not chest_patch.solver.read_reference_spheres().is_empty())
						assert(chest_patch.settings.springDepth.size() == chest_patch.points.size())
						var chest_half_count: int = chest_patch.points.size()/2
						assert(chest_patch.settings.travelCm.slice(0,chest_half_count) == chest_patch.settings.travelCm.slice(chest_half_count))
				assert(g.change(lab,"ez_standard_enabled_set",{"part":id,"value":false}))
				assert(lab.dynamics.patches[0].read_spring_counts().standard == 0)
				assert(g.change(lab,"ez_volume_enabled_set",{"part":id,"value":false}))
				assert(lab.dynamics.soft_stats().regions == 0)
				for option in ["stretch_enabled","bend_enabled","ref_enabled","min_normal"]:
					assert(g.change(lab,"ez_"+option+"_set",{"part":id,"value":false}))
				assert(g.tune_bones(lab,{"enabled":false}))
				for tick in 6: lab._physics_process(1.0/60)
				assert(not lab.dynamics.surface_active)
				assert(lab.dynamics.patches[0].solver.read_spring_counts().reference_pose == 0)
				assert(not lab.dynamics.patches[0].settings.get("softBody",{}).has("restOffsetLocalM"))
				for delta in lab.dynamics.render_deltas: assert(delta.length() < 0.00001)
				assert(g.tune_bones(lab,{}))
				assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"all"}))
				assert(g.overrides.chest.is_empty() and lab.dynamics.soft_stats().regions == 2)
				print("PASS chest graphs ",role)
				continue
			assert(g.change(lab,"ez_curve_select",{"part":id,"activeGraph":"base"}))
			assert(not g.dirty)
			for key in ["base","reference_pose","bend"]:
				var curve := {"points":[{"x":0,"y":0.8},{"x":0.5,"y":0.45},{"x":1,"y":0.2}]}
				assert(g.change(lab, "ez_curve_set", {"part":id,"graph":key,"activeGraph":key,"curve":curve}))
				g.overlay = true
				assert(g.dirty)
				for i in 3: lab._physics_process(1.0/60)
				if key == "base":
					var found := false
					var mesh: ImmediateMesh = lab.cloth_view.mesh
					for j in mesh.get_surface_count():
						if mesh.surface_get_material(j) == lab.cloth_view.dots: found = true
					assert(found)
				if key == "reference_pose" and id == "hair":
					assert(lab.cloth_view.range_count > 0)
				assert(is_equal_approx(g.heat(id,0.5,1.0),0.45))
				if role == "shogun":
					assert(lab.actor.armor.graph_overrides[id].has(key))
				else:
					var ten = lab.tie.ten if id == "tie" else lab.actor.hair.ten
					if id == "tie":
						assert(ten.graph_curves.has(key) and lab.tie._ten_rows > 0)
					else:
						assert(ten.graph_curves_by_part[id].has(key) and ten.quad_count >= 0)
			var midpoint := {"points":[{"x":0,"y":0.5},{"x":0.5,"y":0.5},{"x":1,"y":0.5}]}
			assert(g.change(lab,"ez_curve_set",{"part":id,"graph":"reference_pose","activeGraph":"reference_pose","curve":midpoint}))
			lab._set_view_mode(1)
			for i in 3: lab._physics_process(1.0/60)
			assert(lab.view_mode == 1 and lab.cloth_view.range_count > 0)
			assert(lab.cloth_view.range_links.size() == lab.cloth_view.range_count * 2)
			if role == "shogun": assert(not lab.actor.show_sim_mesh)
			else: assert(not lab.actor.hair.params.debug_sim_mesh and not lab.chest_debug.visible)
			for j in lab.cloth_view.mesh.get_surface_count():
				assert(lab.cloth_view.mesh.surface_get_material(j) != lab.cloth_view.fill)
			for color in lab.cloth_view.range_colors:
				assert(color.is_equal_approx(lab.cloth_view.Palette.range_color(0.05)))
			for solver in solvers_for(lab, role, id):
				var spheres: PackedVector4Array = solver.read_reference_spheres()
				if role != "shogun": assert(not spheres.is_empty())
				for sphere in spheres: assert(is_equal_approx(sphere.w, 0.05))
			assert(g.change(lab,"ez_curve_select",{"part":id,"activeGraph":"base"}))
			lab._set_view_mode(1)
			for i in 3: lab._physics_process(1.0/60)
			var found_points := false
			var mesh: ImmediateMesh = lab.cloth_view.mesh
			for j in mesh.get_surface_count():
				if mesh.surface_get_material(j) == lab.cloth_view.dots: found_points = true
			assert(found_points and lab.cloth_view.range_count > 0)
			var default_standard: float = g.standard_defaults[id]
			var default_stretch: float = g.stretch_defaults[id]
			var other_hair := "hair" if id == "fringe" else "fringe"
			var untouched := solvers_for(lab,role,other_hair) if role == "eve" and id in ["hair","fringe"] else []
			assert(g.change(lab,"ez_standard_set",{"part":id,"value":0.37}))
			assert(is_equal_approx(g.data[id].standard,0.37))
			assert(is_equal_approx(g.data[id].stretch,default_stretch))
			for i in 3: lab._physics_process(1.0/60)
			if role == "eve" and id in ["hair","fringe"]:
				var other := other_hair
				assert(untouched == solvers_for(lab,role,other))
				var fills := 0
				for j in mesh.get_surface_count():
					if mesh.surface_get_material(j) == lab.cloth_view.fill: fills += 1
				assert(fills == cloths_for(lab,role,id).size())
				for mode in [3,2,0,1]:
					g.part_view = mode
					lab._set_view_mode(1)
					assert(lab.cloth_view.visible == (mode != 0))
					assert((lab.cloth_view.bone_count > 0) == (mode == 2))
				assert(not cloths_for(lab,role,other).is_empty())
				for cloth in cloths_for(lab,role,other):
					assert(is_equal_approx(cloth.settings.standardStiffness,g.standard_defaults[other]))
			for cloth in cloths_for(lab,role,id): assert(is_equal_approx(cloth.settings.standardStiffness,0.37))
			for cloth in cloths_for(lab,role,id): assert(is_equal_approx(cloth.settings.stretchStiffness,default_stretch))
			assert(g.change(lab,"ez_stretch_set",{"part":id,"value":0.63}))
			assert(is_equal_approx(g.data[id].stretch,0.63))
			assert(is_equal_approx(g.data[id].standard,0.37))
			for i in 3: lab._physics_process(1.0/60)
			for cloth in cloths_for(lab,role,id):
				assert(is_equal_approx(cloth.settings.standardStiffness,0.37))
				assert(is_equal_approx(cloth.settings.stretchStiffness,0.63))
			assert(not g.change(lab,"ez_standard_enabled_set",{"part":id,"value":0}))
			for enabled in [false,true]:
				assert(g.change(lab,"ez_standard_enabled_set",{"part":id,"value":enabled}))
				for i in 3: lab._physics_process(1.0/60)
				for cloth in cloths_for(lab,role,id):
					assert(cloth.settings.enableStandard == enabled)
					assert((cloth.read_spring_counts().standard > 0) == enabled)
					assert(is_equal_approx(cloth.settings.standardStiffness,0.37))
					assert(cloth.settings.enableStretch and cloth.settings.enableBend)
			assert(not g.change(lab,"ez_min_cm_set",{"part":id,"value":10.1}))
			assert(not g.change(lab,"ez_bend_angle_set",{"part":id,"value":0}))
			assert(g.change(lab,"ez_bend_angle_set",{"part":id,"value":90.0}))
			assert(g.change(lab,"ez_min_cm_set",{"part":id,"value":6.5}))
			assert(g.change(lab,"ez_volume_set",{"part":id,"value":0.43}))
			assert(not g.change(lab,"ez_volume_set",{"part":id,"value":1.1}))
			assert(not g.data[id].volume_enabled)
			for enabled in [false,true]:
				assert(g.change(lab,"ez_stretch_enabled_set",{"part":id,"value":enabled}))
				assert(g.change(lab,"ez_ref_enabled_set",{"part":id,"value":enabled}))
				assert(g.change(lab,"ez_bend_enabled_set",{"part":id,"value":enabled}))
				assert(g.change(lab,"ez_volume_enabled_set",{"part":id,"value":not enabled}))
				assert(g.change(lab,"ez_min_normal_set",{"part":id,"value":enabled}))
				for i in 3: lab._physics_process(1.0/60)
				for cloth in cloths_for(lab,role,id):
					assert(cloth.settings.enableStretch == enabled)
					if not enabled:
						assert(cloth.settings.get("enableDistanceSpring",true) == false)
						assert(cloth.solver.read_spring_counts().reference_pose == 0)
						assert(cloth.solver.read_reference_spheres().is_empty())
					assert(cloth.settings.enableBend == enabled)
					if not enabled:
						assert(cloth.read_spring_counts().bend == 0)
						assert(is_equal_approx(cloth.settings.softBody.volume.strength,0.43))
					assert((cloth.solver.get_soft_body_stats().regions > 0) == (not enabled))
					assert(cloth.settings.get("enableMinNormal",true) == enabled)
					assert(is_equal_approx(cloth.settings.minNormalSlackCm,6.5))
					assert(is_equal_approx(cloth.settings.bendMaxAngleDeg,90.0))
					if id == "tie": assert((cloth.read_spring_counts().min_normal > 0) == enabled)
			var pinned := {"points":[{"x":0,"y":1},{"x":0.5,"y":1},{"x":1,"y":1}]}
			assert(g.change(lab,"ez_curve_set",{"part":id,"graph":"base","activeGraph":"base","curve":pinned}))
			for i in 3: lab._physics_process(1.0/60)
			assert(is_equal_approx(g.data[id].standard,0.37))
			assert(is_equal_approx(g.data[id].stretch,0.63))
			for cloth in cloths_for(lab,role,id):
				assert(is_equal_approx(cloth.settings.standardStiffness,0.37))
				assert(is_equal_approx(cloth.settings.stretchStiffness,0.63))
			assert(g.data[id].fixed_pct == 0)
			for solver in solvers_for(lab,role,id):
				assert(solver.read_spring_counts().movable > 0)
			assert(not g.change(lab,"ez_fixed_pct_set",{"part":id,"value":101}))
			assert(g.change(lab,"ez_fixed_pct_set",{"part":id,"value":30}))
			assert(g.fixed(g.overrides[id], 0.3) and not g.fixed(g.overrides[id],0.31))
			assert(g.change(lab,"ez_fixed_pct_set",{"part":id,"value":100}))
			for i in 3: lab._physics_process(1.0/60)
			var solvers := solvers_for(lab, role, id)
			assert(not solvers.is_empty())
			for solver in solvers:
				var states: PackedByteArray = solver.read_particle_states()
				assert(not states.is_empty())
				for state in states: assert(state == 0)
			assert(g.change(lab,"ez_fixed_pct_set",{"part":id,"value":0}))
			var independent: String = g.profile_json()
			assert(JSON.parse_string(independent)[id].fixed_pct == 0)
			g.restore(lab, JSON.stringify({id:{"base":pinned}}))
			assert(g.data[id].fixed_pct == 100)
			if role == "eve" and id == "hair":
				assert(g.data.fringe.fixed_pct == 100)
				assert(g.change(lab,"ez_curve_reset",{"part":"fringe","graph":"all"}))
			g.restore(lab, independent)
			assert(g.data[id].fixed_pct == 0)
			var free := {"points":[{"x":0,"y":0},{"x":0.5,"y":0.005},{"x":1,"y":0.01}]}
			assert(g.change(lab,"ez_curve_set",{"part":id,"graph":"base","activeGraph":"base","curve":free}))
			for i in 3: lab._physics_process(1.0/60)
			assert(is_equal_approx(g.data[id].standard,0.37))
			assert(is_equal_approx(g.data[id].stretch,0.63))
			for cloth in cloths_for(lab,role,id):
				assert(is_equal_approx(cloth.settings.standardStiffness,0.37))
				assert(is_equal_approx(cloth.settings.stretchStiffness,0.63))
			solvers = solvers_for(lab, role, id)
			if id == "tie": assert(lab.tie.ten.solver.read_spring_counts().min_normal > 0)
			assert(not solvers.is_empty())
			for solver in solvers:
				assert(solver.read_constraint_lines(1).is_empty())
				assert(solver.read_spring_counts().movable > 0)
				assert(solver.read_spring_counts().standard > 0)
			assert(g.change(lab,"ez_curve_select",{"part":id,"activeGraph":"reference_pose"}))
			lab._set_view_mode(1)
			assert(lab.cloth_view.range_count == 0 and lab.cloth_view.range_links.is_empty())
			assert(lab.cloth_view.mesh.get_surface_count() == 0)
			var stored := JSON.stringify(g.overrides)
			print("PASS free ", role, " ", id)
			g.mark_saved()
			assert(not g.dirty)
			assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"all"}))
			assert(g.dirty)
			g.restore(lab,stored)
			assert(not g.dirty and g.data[id].min_normal)
			assert(is_equal_approx(g.data[id].min_cm,6.5) and is_equal_approx(g.data[id].bend_angle,90.0))
			assert(is_equal_approx(g.data[id].standard,0.37))
			assert(is_equal_approx(g.data[id].stretch,0.63))
			for i in 3: lab._physics_process(1.0/60)
			for cloth in cloths_for(lab,role,id):
				assert(is_equal_approx(cloth.settings.standardStiffness,0.37))
				assert(is_equal_approx(cloth.settings.stretchStiffness,0.63))
			assert(g.change(lab,"ez_curve_reset",{"part":id,"graph":"all"}))
			g.mark_saved()
			lab._physics_process(1.0/60)
			assert(g.overrides[id].is_empty())
			print("PASS graphs ", role, " ", id)
	lab.free()
	quit(0)

func check_virtual_collision_mode() -> void:
	const Graphs = preload("res://scripts/sim_graphs.gd")
	var cfg := {}
	Graphs.bind_options(cfg,{})
	assert(cfg.virtualCollisionMode == "centroid", "default preset must use the centroid")
	for pair in [[0,"centroid"],[1,"centroid"],[2,"off"]]:
		cfg = {}
		Graphs.bind_options(cfg,{"virtual_collision_mode":pair[0]})
		assert(cfg.virtualCollisionMode == pair[1], "virtual collision mode mapping mismatch: " + str(pair))
	assert("virtual_collision_mode" in Graphs.PARAMS, "virtual collision mode must persist in graph params")
	var graphs = Graphs.new()
	graphs.overrides = {"hair":{}}
	var lab := {"role":"tachy", "lod_level":0}
	for pair in [[0,"centroid"],[1,"centroid"],[2,"off"]]:
		lab.lod_level = pair[0]
		var runtime: Dictionary = graphs.runtime_curves(lab,"hair")
		cfg = {}
		Graphs.bind_options(cfg,runtime)
		assert(cfg.virtualCollisionMode == pair[1], "automatic VCP LOD mismatch: " + str(pair))
	graphs.overrides.hair.virtual_collision_mode = 2
	lab.lod_level = 0
	assert(graphs.runtime_curves(lab,"hair").virtual_collision_mode == 2, "manual VCP mode must override automatic LOD")
	graphs.overrides.hair.erase("virtual_collision_mode")
	lab.role = "shogun"
	lab.lod_level = 0
	assert(graphs.runtime_curves(lab,"hair").virtual_collision_mode == 1, "Shogun automatic VCP uses detail 1")
	print("PASS automatic VCP LOD 0 and 1 centroid / 2 off, manual override, Shogun centroid")
