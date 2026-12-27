extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var pack := OS.get_environment("SHOGUN_PCK")
	if not pack.is_empty() and not ProjectSettings.load_resource_pack(pack, false):
		quit(1)
		return
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var roles := ["tachy", "eve"]
	if not pack.is_empty(): roles.append("shogun")
	for role in roles:
		lab.load_actor(role)
		for mode in [1,2,3,4,0]:
			lab.gizmo("view_mode")
			lab._physics_process(1.0 / 60)
			if lab.view_mode != mode:
				quit(1)
				return
			var check_overlay: bool = mode in [2,4] or (role != "shogun" and mode in [1,3])
			if lab.cloth_view.visible != check_overlay or (check_overlay and lab.cloth_view.mesh.get_surface_count() == 0):
				quit(1)
				return
			var view = lab.cloth_view
			if mode in [2,4]:
				var surface: int = view.mesh.get_surface_count() - 1
				var verts: PackedVector3Array = view.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				if view.bone_count < 2 or verts.size() != 24 * view.bone_count or view.mesh.surface_get_material(surface) != view.bone_material:
					push_error("Missing solid mapped bones for " + role)
					quit(1)
					return
				for k in range(0, verts.size(), 3):
					if not verts[k].is_finite() or (verts[k+1]-verts[k]).cross(verts[k+2]-verts[k]).length_squared() <= 0.0:
						push_error("Degenerate mapped bone face")
						quit(1)
						return
				print("PASS octahedra ", role, " mode=", mode, " count=", view.bone_count)
			elif view.bone_count != 0:
				quit(1)
				return
			if role != "shogun" and mode in [1,3]:
				var overlay: Mesh = lab.cloth_view.mesh
				var colors: PackedColorArray = overlay.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
				if colors.is_empty() or colors[0].r < 0.9:
					push_error("Missing root color")
					quit(1)
					return
				if role == "eve" and lab.actor.hair.strands.size() != 14:
					push_error("Unexpected Eve strand count")
					quit(1)
					return
			if role == "shogun":
				if mode in [3,4] and (lab.actor.last_col_stats.disabled == 0 or lab.actor.last_col_stats.active == 0):
					push_error("Missing Shogun pins or free particles")
					quit(1)
					return
				if lab.actor.show_colliders != (mode in [3,4]) or lab.actor.show_sim_mesh != (mode in [1,4]):
					quit(1)
					return
			else:
				# The tail hull replaces the old torso segment.
				var ten = lab.actor.hair.ten
				if ten._arm_sources.size() != 4 or lab.dynamics.garment_shapes.size() != lab.dynamics.arm_shapes.size() + 2:
					push_error("Unexpected body collider count for " + role)
					quit(1)
					return
				for ribbon in ten.ribbons:
					if ribbon.cloth.solver.get_collision_set() != ten._collision_set(lab.actor.hair,ribbon.zone):
						push_error("Hair ribbon is not using the shared collider set")
						quit(1)
						return
				var hair = lab.actor.hair.debug_mesh
				if hair.visible != (mode in [1,4]) or lab.chest_debug.visible != (mode != 0):
					quit(1)
					return
				if mode in [3,4]:
					var solids: Node3D = lab.chest_debug.solids
					if not solids.is_visible_in_tree() or solids.get_child_count() != lab.dynamics.garment_shapes.size() + 1 + ten.tail_shapes.size():
						push_error("Wrong solid collider count for " + role)
						quit(1)
						return
					for part in solids.get_children():
						if part.mesh.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES or part.mesh.surface_get_array_len(0) < 3:
							push_error("Missing solid collider geometry")
							quit(1)
							return
				if mode in [1,4] and (hair.mesh.get_surface_count() == 0 or lab.chest_debug.mesh.get_surface_count() == 0):
					quit(1)
					return
		if not check_constraints(lab):
			push_error("Constraint view or native Slomo failed for " + role)
			quit(1)
			return
		if role != "shogun" and not check_hair_contacts(lab):
			push_error("Hair collider check failed for " + role)
			quit(1)
			return
		print("PASS view cycle ", role)
	quit()

func check_hair_contacts(lab) -> bool:
	if not lab.set_soft_mask(0): return false
	var h = lab.actor.hair
	var ten = h.ten
	ten.quad_count = -1 # Rebuild the ribbons as after a topology change.
	lab.pose(1.0 / 60)
	var head: Transform3D = h.rig.global_transform * h.rig.get_bone_global_pose(h.head_bone)
	var poses: Array[Transform3D] = lab.dynamics.arm_poses.duplicate()
	for ribbon in ten.ribbons:
		if ribbon.cloth.solver.get_collision_set() != (ten._arm_set if ribbon.zone == h.Zone.FRONT_BANG else ten.tail_set): return false
	var face: Dictionary = h.face_shape
	if face.type != "taperedCapsule" or face.radius >= face.endRadius: return false
	if not ten._local_poses[poses.size()].is_equal_approx(h.face_pose): return false
	var axis := Vector3.UP * (0.5 * float(face.height))
	var chin: Vector3 = h._head_rest * (h.face_pose * -axis)
	var skull: Vector3 = h._head_rest * (h.face_pose * axis)
	if chin.y >= skull.y or chin.z <= skull.z: return false
	if absf(chin.y-face.radius-1.50) > 0.009 or absf(skull.z-face.endRadius+0.064) > 0.004: return false
	if absf(skull.y+face.endRadius-1.698) > 0.004: return false
	print("PASS ",lab.role," chin ",chin," r=",face.radius," skull ",skull," r=",face.endRadius)
	for source in ten._arm_sources:
		if not (head * ten._local_poses[source]).is_equal_approx(poses[source]): return false
	for i in poses.size():
		poses[i] = Transform3D(Basis.IDENTITY, Vector3(10,10,10))
	for ribbon in ten.ribbons:
		if ribbon.zone not in [h.Zone.PONYTAIL, h.Zone.TACHY_HAIR]: continue
		var solver = ribbon.cloth.solver
		var tip: Vector3 = h.p_pos[ribbon.ids[-1]]
		# Reset between probes so speed-limited strands cannot retain the last push.
		var seed := PackedVector3Array()
		for id in ribbon.ids: seed.append(h.p_pos[id])
		if not ten.update_body(h.rig, head, poses): return false
		if not reset_probe(solver, seed): return false
		var baseline: PackedVector3Array = solver.finish_projection(h.p_pos, ribbon.ids)
		if baseline.is_empty(): return false
		for i in poses.size():
			# Move just this shape over the tip. Each arm must resolve contact,
			# while hand shapes including tapered thumbs must leave it unchanged.
			poses[i] = head * Transform3D(Basis.IDENTITY, tip - Vector3.RIGHT * 0.005)
			if not ten.update_body(h.rig, head, poses): return false
			if not reset_probe(solver, seed): return false
			var pts: PackedVector3Array = solver.finish_projection(h.p_pos, ribbon.ids)
			if pts.is_empty(): return false
			var shift := pts[-1].distance_to(tip)
			if i < 4: # Only the two upper arms and forearms are bound by default.
				if shift < 0.02 or solver.read_particle_states()[-1] != 2: return false
			elif pts[-1].distance_to(baseline[-1]) > 0.0001: return false
			poses[i].origin = Vector3(10,10,10)
		if ten.tail_shapes.size() != (7 if lab.role == "eve" else 3): return false
		for k in 2:
			if ten.tail_shapes[k].type != "hull" or ten.tail_shapes[k].triangles.is_empty(): return false
		if not ten.tail_poses[0].origin.is_equal_approx(ten.tail_poses[1].origin): return false
		var joint: Vector3 = h.rig.get_bone_global_rest(h.rig.find_bone("Bip001-Spine1")).origin
		var lumbar := back_z(ten.tail_shapes, joint, 1.198)
		var upper := back_z(ten.tail_shapes, joint, 1.36)
		var lower := back_z(ten.tail_shapes, joint, 1.04)
		print("BACK ", lab.role, " lower/lumbar/upper mm=", Vector3(lower,lumbar,upper)*1000)
		if not is_finite(lumbar) or not is_finite(upper) or not is_finite(lower): return false
		if lumbar - upper < 0.03 or lumbar - lower < 0.06: return false
		var neck: Dictionary = ten.tail_shapes[2]
		if neck.type != "taperedCapsule" or neck.radius <= neck.endRadius or neck.endRadius <= 0: return false
		var neck_pose: Transform3D = ten.tail_poses[2]
		var base: Vector3 = h.rig.global_transform * h.rig.get_bone_global_pose(h.rig.find_bone("Bip001-Neck")).origin
		var top: Vector3 = h.rig.global_transform * h.rig.get_bone_global_pose(h.rig.find_bone("Bip001-Head")).origin
		if not neck_pose.origin.is_equal_approx((base + top) * 0.5): return false
		if neck_pose.basis.y.dot(base.direction_to(top)) < 0.999: return false
		print("PASS ", lab.role, " neck taper ", neck.radius, " -> ", neck.endRadius, " height=", neck.height)
		var local: Array[Transform3D] = ten._local_poses.duplicate()
		for shape in ten.tail_shapes:
			if not (head * local[shape.source]).is_equal_approx(ten.tail_poses[shape.source - ten.tail_shapes[0].source]): return false
		local.fill(Transform3D(Basis.IDENTITY, Vector3(10,10,10)))
		# Move each cap onto the same mobile particle, with all other shapes far away.
		for sign_y in [-1.0,1.0]:
			var radius: float = face.radius if sign_y < 0 else face.endRadius
			var outward: Vector3 = Vector3.UP * float(sign_y)
			local[poses.size()] = Transform3D(Basis.IDENTITY,tip-axis*sign_y-outward*(radius-0.012))
			if not ten.tail_set.set_driver_poses(local) or not reset_probe(solver, seed): return false
			var hit: PackedVector3Array = solver.finish_projection(h.p_pos,ribbon.ids)
			if hit.is_empty() or (hit[-1]-tip).dot(outward) < 0.01 or solver.read_particle_states()[-1] != 2:
				push_error("Missing face cap contact " + str(sign_y))
				return false
			print("PASS ",lab.role," face cap ",sign_y," push mm=",(hit[-1]-tip).dot(outward)*1000.0)
		local[poses.size()].origin = Vector3(10,10,10)
		for shape in ten.tail_shapes:
			var probe := Vector3.RIGHT * 0.005
			if shape.type == "hull": probe.y = -0.10 if shape.source == ten.tail_shapes[0].source else 0.12
			local[shape.source] = Transform3D(Basis.IDENTITY, tip - probe)
			if not ten.tail_set.set_driver_poses(local): return false
			if not reset_probe(solver, seed): return false
			var projected: PackedVector3Array = solver.finish_projection(h.p_pos, ribbon.ids)
			if projected.is_empty() or projected[-1].distance_to(tip) < 0.03: return false
			local[shape.source].origin = Vector3(10,10,10)
		print("PASS ", lab.role, " waist/chest triangles=", ten.tail_shapes[0].triangles.size()/3, "/", ten.tail_shapes[1].triangles.size()/3)
		print("PASS hair contact ", lab.role)
		return true
	return false

func reset_probe(solver, seed: PackedVector3Array) -> bool:
	var points: PackedVector3Array = solver.advance(seed, PackedVector4Array(), Transform3D.IDENTITY, Vector3.ZERO, 1.0 / 60, true)
	return points.size() == seed.size()

# Sample the cooked hull surfaces along the center of the back in bind pose.
func back_z(shapes: Array, joint: Vector3, height: float) -> float:
	var z := INF
	var start := Vector3(0.001, height, -0.3) - joint
	for k in 2:
		var vertices: PackedVector3Array = shapes[k].triangles
		for i in range(0, vertices.size(), 3):
			var hit = Geometry3D.ray_intersects_triangle(start, Vector3.BACK, vertices[i], vertices[i+1], vertices[i+2])
			if hit != null: z = minf(z, hit.z + joint.z)
	return z

func gravity_drop(rate: float) -> float:
	var solver = ClassDB.instantiate("EzClothSolver")
	var points := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.BACK, Vector3.RIGHT + Vector3.BACK])
	var cfg := {"targetFramerate":60,"subSteps":1,"slowMotionFactor":rate,"enableDistance":false,"enableLocalRange":false}
	if not solver.configure(points, PackedInt32Array([0,1,2,2,1,3]), PackedFloat32Array([1,1,1,1]), cfg): return -1.0
	var result: PackedVector3Array
	for reset in [true,false]:
		result = solver.advance(points,PackedVector4Array(),Transform3D.IDENTITY,Vector3.DOWN*9.81,1.0/60,reset)
		if result.size() != 4: return -1.0
	return -result[0].y

func check_constraints(lab) -> bool:
	var full := gravity_drop(1.0)
	var slow := gravity_drop(0.75)
	print("SLOMO drop=", full, " slow=", slow)
	if full <= 0 or absf(slow/full - 0.5625) > 0.001: return false
	if lab.cloth_slomo != 0.75: return false
	lab.gizmo("speed", 0.75)
	lab.gizmo("cloth_slomo", 0.5)
	var start: float = lab.elapsed
	for i in 12: lab._physics_process(1.0/60)
	if absf(lab.elapsed - start - 0.15) > 0.0001: return false
	lab.gizmo("speed", 0.0)
	var frozen: float = lab.elapsed
	var clip_time: float = lab.actor.anim_time if lab.role == "shogun" else frozen
	var before: PackedVector3Array = (lab.actor.model.sim_points if lab.role == "shogun" else lab.actor.hair.p_pos).duplicate()
	for i in 12: lab._physics_process(1.0/60)
	if lab.elapsed != frozen or lab.cloth_slomo != 0.5: return false
	if lab.role == "shogun" and lab.actor.anim_time != clip_time: return false
	if before == (lab.actor.model.sim_points if lab.role == "shogun" else lab.actor.hair.p_pos): return false
	print("PASS animation paused with active cloth ", lab.role)
	lab.gizmo("speed", 0.75)
	if lab.role == "shogun":
		if lab.actor.model.cloak_cloth.solver.slow_motion_factor != 0.5: return false
		for panel in lab.actor.armor.panels:
			if panel.cloth.solver.slow_motion_factor != 0.5: return false
	else:
		for level in [1,0]:
			if not lab.set_lod_level(level): return false
			if lab.dynamics.bone_solver.slow_motion_factor != 0.5: return false
			if lab.dynamics.patches[0].solver.slow_motion_factor != 0.5: return false
		if lab.tie.available and lab.tie.ten.solver.slow_motion_factor != 0.5: return false
		lab.actor.hair.ten.quad_count = -1
		lab.pose(1.0/60)
		for ribbon in lab.actor.hair.ten.ribbons:
			if ribbon.cloth.solver.slow_motion_factor != 0.5: return false
			var tail: bool = ribbon.zone == lab.actor.hair.Zone.PONYTAIL
			if (ribbon.cloth.settings.get("contactIterations", 1) > 1) != (tail and lab.contact_mode not in ["edge", "triangle"]): return false
	for mode in [1,2,3,4,0]:
		lab.gizmo("constraint_mode")
		lab._physics_process(1.0/60)
		if lab.constraint_mode != mode or lab.view_mode != 0: return false
		var mesh: Mesh = lab.cloth_view.mesh
		if mode == 0:
			if mesh.get_surface_count() != 0: return false
			continue
		if mesh.get_surface_count() != 1: return false
		var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		if vertices.is_empty() or vertices.size() % 2 != 0: return false
		for v in vertices:
			if not v.is_finite(): return false
		print("CONSTRAINT ", lab.role, " mode=", mode, " lines=", vertices.size()/2)
	lab.gizmo("home")
	return lab.cloth_slomo == 0.75 and lab.playback_rate == 1.0
