extends RefCounted
## Raycast (#69..#74), CollisionProfile (#75..#76), and Havok SDK Stress & Destruction (#77..#85).

static func build(b, demo_id: int, root: Node3D) -> void:
	match demo_id:
		69: _build_69_200_rays_convex(b)
		70: _build_70_1000_rays_5k_mesh(b, root)
		71: _build_71_1000_rays_20k_mesh(b, root, false)
		72: _build_71_1000_rays_20k_mesh(b, root, true)
		73: _build_73_74_1000_rays_boxes(b, false)
		74: _build_73_74_1000_rays_boxes(b, true)
		75: _build_75_team_collide(b)
		76: _build_76_team_overlap(b)
		77: _build_77_ragdoll_crowd(b)
		78: _build_78_fast_car_ragdoll_stairs(b)
		79: _build_79_vehicle_fleet(b, root)
		80: _build_80_articulated_trucks(b)
		81: _build_81_character_crowd(b, root)
		82: _build_82_character_stairs_sweepers(b)
		83: _build_83_breakable_walls(b)
		84: _build_84_building_collapse(b)
		85: _build_85_arch_bridge_voronoi(b)
		86: _build_ism_profile_voxel(b, 24, false)
		87: _build_ism_profile_voxel(b, 24, true)
		88: _build_ism_profile_voxel(b, 64, false)
		89: _build_ism_profile_voxel(b, 64, true)
		90: _build_ism_profile_voxel(b, 144, false)
		91: _build_ism_profile_voxel(b, 144, true)


static func step(b, demo_id: int, tick: int, root: Node3D) -> void:
	match demo_id:
		69: _step_69_rays(b, tick)
		70: _step_70_rays(b, tick)
		71: b.last_ray_hits = b._run_batch_rays(b.ray_origins, b.ray_ends)
		72: _step_72_rays(b, tick)
		73: _step_73_rays(b, tick)
		74: _step_74_rays(b, tick)
		75: _step_75_team_collide(b, tick, root)
		76: _step_76_team_overlap(b, tick, root)
		77: _step_77_ragdoll_shockwave(b, tick)
		78: _step_78_fast_cars(b, tick)
		79: _step_79_vehicle_fleet(b, tick)
		80: _step_80_articulated_trucks(b, tick)
		81: _step_81_character_crowd(b, tick)
		82: _step_82_character_stairs_sweepers(b, tick)
		83: _step_83_walls(b, tick, root)
		84: _step_84_building(b, tick, root)
		85: _step_85_arch_bridge(b, tick, root)
		87, 89, 91: _step_ism_profile_blast(b, tick)


# ===========================================================================
# 6. RAYCAST (#69..#74)
# ===========================================================================
static func _build_69_200_rays_convex(b) -> void:
	b.set_gravity(0.0)
	b._add_ground(12.0, -1.0)
	var specs := [
		[b._make_sphere_shape(0.5), -8.0, b.SHAPE_SPHERE, Vector3.ONE, Color(0.95, 0.35, 0.30)],
		[b._make_capsule_shape(0.5, 2.0), -4.0, b.SHAPE_CAPSULE, Vector3(1.0, 1.0, 1.0), Color(0.28, 0.88, 0.52)],
		[b._make_box_shape(Vector3(0.5, 0.5, 0.5)), 0.0, b.SHAPE_BOX, Vector3.ONE, Color(0.22, 0.78, 0.96)],
		[b._make_cone_convex_shape(0.5, 1.2, 16), 4.0, b.SHAPE_CONE, Vector3(1.0, 1.2, 1.0), Color(0.96, 0.65, 0.22)],
		[b._make_cylinder_convex_shape(0.5, 1.2, 16), 8.0, b.SHAPE_CYLINDER, Vector3(1.0, 1.2, 1.0), Color(0.84, 0.38, 0.90)],
	]
	for sp in specs:
		var idx: int = b._add_body(sp[0], Transform3D(Basis.IDENTITY, Vector3(sp[1], 5.0, 0.0)), true, 1.0, sp[2], sp[3], sp[4])
		PhysicsServer3D.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3(1.0, 1.0, 1.0))
	b.ray_origins.resize(201)
	b.ray_ends.resize(201)


static func _step_69_rays(b, tick: int) -> void:
	var z := sin(float(tick) * 0.05) * 1.5
	for i in range(201):
		var x := -10.0 + float(i) * 0.1
		b.ray_origins[i] = Vector3(x, 10.0, z)
		b.ray_ends[i] = Vector3(x, 0.0, z)
	b.last_ray_hits = b._run_batch_rays(b.ray_origins, b.ray_ends)


static func _build_70_1000_rays_5k_mesh(b, root: Node3D) -> void:
	# Exact 1:1 parity with PhysicsTests pb1000RaysMovingOverMesh.h (5000 tris, s=5, s2=25, upward winding)
	b.set_gravity(0.0)
	var faces := PackedVector3Array()
	for _i in range(5000):
		var c = Vector3(b.rng.randf_range(-100.0, 100.0), b.rng.randf_range(-10.0, 10.0), b.rng.randf_range(-100.0, 100.0))
		var v1 = c + Vector3(b.rng.randf_range(-5.0, 5.0), b.rng.randf_range(-5.0, 5.0), b.rng.randf_range(-5.0, 5.0))
		var v2 = c + Vector3(b.rng.randf_range(-5.0, 5.0), b.rng.randf_range(-5.0, 5.0), b.rng.randf_range(-5.0, 5.0))
		var v3 = c + Vector3(b.rng.randf_range(-25.0, 25.0), b.rng.randf_range(-5.0, 5.0), b.rng.randf_range(-25.0, 25.0))
		# Godot reverses winding (v2,v1,v0), so ensure (v1-v0)x(v2-v0) points -Y in Godot -> +Y in Jolt/Havok
		if (v2 - v1).cross(v3 - v1).y > 0.0:
			var tmp: Vector3 = v2; v2 = v3; v3 = tmp
		faces.append(v1); faces.append(v2); faces.append(v3)
	var ms = b._make_concave_mesh_shape(faces, false)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE)
	b._add_visual_mesh(root, faces, Color(0.24, 0.36, 0.54))
	b.ray_origins.resize(1001)
	b.ray_ends.resize(1001)


static func _step_70_rays(b, tick: int) -> void:
	var z := sin(float(tick) * 0.025) * 50.0
	for i in range(1001):
		var x := -50.0 + float(i) * 0.1
		b.ray_origins[i] = Vector3(x, 100.0, z)
		b.ray_ends[i] = Vector3(x - 30.0, -100.0, z + 70.0)
	b.last_ray_hits = b._run_batch_rays(b.ray_origins, b.ray_ends)


static func _build_71_1000_rays_20k_mesh(b, root: Node3D, with_cylinders: bool) -> void:
	b.set_gravity(0.0)
	var faces: PackedVector3Array = b._build_heightfield_faces(100.0, 100.0, 100, 100, 2.0, 1.0)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE)
	b._add_visual_mesh(root, faces, Color(0.18, 0.32, 0.44))
	if with_cylinders:
		var cyl = b._make_cylinder_convex_shape(1.0, 2.0, 12)
		for ix in range(19):
			for iz in range(19):
				b._add_body(cyl, Transform3D(Basis.IDENTITY, Vector3(-45.0 + float(ix) * 5.0, 6.0, -45.0 + float(iz) * 5.0)), false, 0.0, b.SHAPE_CYLINDER, Vector3(2.0, 2.0, 2.0), Color(0.92, 0.56, 0.24))
	b.ray_origins.resize(1001)
	b.ray_ends.resize(1001)
	for i in range(1001):
		var x := -50.0 + float(i) * 0.1
		b.ray_origins[i] = Vector3(x, 3.0, -50.0)
		b.ray_ends[i] = Vector3(x, 2.5, 50.0)


static func _step_72_rays(b, tick: int) -> void:
	var y := 15.0 + sin(float(tick) * 0.04) * 10.0
	for i in range(1001):
		var x := -50.0 + float(i) * 0.1
		b.ray_origins[i] = Vector3(x, y, -50.0)
		b.ray_ends[i] = Vector3(x, 0.0, 50.0)
	b.last_ray_hits = b._run_batch_rays(b.ray_origins, b.ray_ends)


static func _build_73_74_1000_rays_boxes(b, shooting_into: bool) -> void:
	b.set_gravity(0.0)
	var bs = b._make_box_shape(Vector3(0.5, 1.0, 0.5))
	for ix in range(20):
		for iz in range(20):
			for iy in range(8):
				var col := Color.from_hsv(0.52 + 0.04 * float(iy), 0.65, 0.85)
				b._add_body(bs, Transform3D(Basis.IDENTITY, Vector3(-47.5 + float(ix) * 5.0, 5.0 * float(iy + 1), -47.5 + float(iz) * 5.0)), false, 0.0, b.SHAPE_BOX, Vector3(1.0, 2.0, 1.0), col)
	b.ray_origins.resize(1001)
	b.ray_ends.resize(1001)
	b.demo_state["into"] = shooting_into


static func _step_73_rays(b, tick: int) -> void:
	var z := sin(float(tick) * 0.025) * 50.0
	for i in range(1001):
		var x := -50.0 + float(i) * 0.1
		b.ray_origins[i] = Vector3(x, 60.0, z)
		b.ray_ends[i] = Vector3(x, 0.0, z)
	b.last_ray_hits = b._run_batch_rays(b.ray_origins, b.ray_ends)


static func _step_74_rays(b, tick: int) -> void:
	var y := 25.0 + sin(float(tick) * 0.04) * 25.0
	for i in range(1001):
		var x := -50.0 + float(i) * 0.1
		b.ray_origins[i] = Vector3(x, y, -60.0)
		b.ray_ends[i] = Vector3(x, 5.0, 60.0)
	b.last_ray_hits = b._run_batch_rays(b.ray_origins, b.ray_ends)


# ===========================================================================
# 7. COLLISION PROFILE (#75..#76)
# ===========================================================================
const TEAM_COLORS := [Color(0.95, 0.25, 0.25), Color(0.22, 0.88, 0.42), Color(0.24, 0.56, 0.98)]

static func _build_75_team_collide(b) -> void:
	var fs = b._make_box_shape(Vector3(10.0, 0.2, 10.0))
	var floor_rids: Array = []
	var floor_slots: Array = []
	var ys := [18.0, 12.0, 6.0]
	for i in range(3):
		var layer := 1 << (i + 1)
		var idx: int = b._add_body(fs, Transform3D(Basis.IDENTITY, Vector3(0, ys[i], 0)), false, 0.0, b.SHAPE_BOX, Vector3(20.0, 0.4, 20.0), TEAM_COLORS[i], 0.85, 0.15, 0.0, 0.0, layer, layer)
		floor_rids.append(b.body_rids[idx])
		floor_slots.append(b.body_slot[idx])
	b.demo_state["floor_rids"] = floor_rids
	b.demo_state["floor_slots"] = floor_slots
	b.demo_state["box_shape"] = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	b.demo_state["spawned"] = 0
	b.demo_state["rot_step"] = 0


static func _step_75_team_collide(b, tick: int, root: Node3D) -> void:
	var ps := PhysicsServer3D
	var st: Dictionary = b.demo_state
	# Spawn 3 RGB boxes every 90 ticks (1.5s), cap 200
	if tick % 90 == 0 and int(st.spawned) < 198:
		var xs := [-6.0, 0.0, 6.0]
		for i in range(3):
			var layer := 1 << (i + 1)
			var jx = b.rng.randf_range(-0.6, 0.6)
			var jz = b.rng.randf_range(-0.6, 0.6)
			b._add_body(st.box_shape, Transform3D(Basis.IDENTITY, Vector3(xs[i] + jx, 28.0, jz)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, TEAM_COLORS[i], 0.85, 0.15, 0.0, 0.0, layer, layer)
			st.spawned = int(st.spawned) + 1
		b._grow_multimesh_for(root, b.SHAPE_BOX)
	# Rotate floor team layers every 450 ticks (7.5s) and wake all dynamic boxes
	if tick > 0 and tick % 450 == 0:
		st.rot_step = (int(st.rot_step) + 1) % 3
		for i in range(3):
			var team: int = (i + int(st.rot_step)) % 3
			var layer: int = 1 << (team + 1)
			ps.body_set_collision_layer(st.floor_rids[i], layer)
			ps.body_set_collision_mask(st.floor_rids[i], layer)
			b.group_colors[b.SHAPE_BOX][st.floor_slots[i]] = TEAM_COLORS[team]
			if b.group_mm[b.SHAPE_BOX] != null:
				b.group_mm[b.SHAPE_BOX].set_instance_color(st.floor_slots[i], TEAM_COLORS[team])
		for idx in range(b.body_rids.size()):
			if b.body_dynamic[idx] != 0:
				ps.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_SLEEPING, false)


static func _build_76_team_overlap(b) -> void:
	var fs = b._make_box_shape(Vector3(10.0, 0.2, 10.0))
	var floor_ys := [18.0, 12.0, 6.0]
	var floor_slots: Array = []
	for i in range(3):
		var idx: int = b._add_body(fs, Transform3D(Basis.IDENTITY, Vector3(0, floor_ys[i], 0)), false, 0.0, b.SHAPE_BOX, Vector3(20.0, 0.4, 20.0), TEAM_COLORS[i].darkened(0.25), 0.0, 0.5, 0.0, 0.0, 0, 0)
		floor_slots.append(b.body_slot[idx])
	b.demo_state["floor_ys"] = floor_ys
	b.demo_state["floor_slots"] = floor_slots
	b.demo_state["floor_teams"] = [0, 1, 2]
	b.demo_state["box_shape"] = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	b.demo_state["boxes"] = [] # [{idx, rid, team, frozen}]


static func _step_76_team_overlap(b, tick: int, root: Node3D) -> void:
	var ps := PhysicsServer3D
	var st: Dictionary = b.demo_state
	var boxes: Array = st.boxes
	if tick % 18 == 0 and boxes.size() < 195:
		var xs := [-6.0, 0.0, 6.0]
		var cnt := boxes.size()
		for i in range(3):
			var jx := float((cnt % 5) - 2) * 0.35
			var jz := float(((cnt / 5) % 5) - 2) * 0.35
			var idx: int = b._add_body(st.box_shape, Transform3D(Basis.IDENTITY, Vector3(xs[i] + jx, 28.0, jz)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, TEAM_COLORS[i], 0.0, 0.5, 0.0, 0.0, 0, 0)
			boxes.append({"idx": idx, "rid": b.body_rids[idx], "team": i, "frozen": false})
		b._grow_multimesh_for(root, b.SHAPE_BOX)

	# Overlap check against 3 non-blocking trigger floors -> freeze matching team
	var fys: Array = st.floor_ys
	var fteams: Array = st.floor_teams
	for bx in boxes:
		if bx.frozen:
			continue
		var xf: Transform3D = ps.body_get_state(bx.rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var p := xf.origin
		for fi in range(3):
			if int(bx.team) == int(fteams[fi]) and absf(p.x) <= 10.0 and absf(p.z) <= 10.0 and absf(p.y - float(fys[fi])) <= 0.65:
				bx.frozen = true
				ps.body_set_mode(bx.rid, PhysicsServer3D.BODY_MODE_STATIC)
				ps.body_set_state(bx.rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
				ps.body_set_state(bx.rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
				b.body_dynamic[bx.idx] = 0
				break

	# Rotate channels every 300 ticks (5s) and release frozen boxes
	if tick > 0 and tick % 300 == 0:
		var rot := (int(fteams[0]) + 1) % 3
		for fi in range(3):
			var tm := (fi + rot) % 3
			fteams[fi] = tm
			b.group_colors[b.SHAPE_BOX][st.floor_slots[fi]] = TEAM_COLORS[tm].darkened(0.25)
			if b.group_mm[b.SHAPE_BOX] != null:
				b.group_mm[b.SHAPE_BOX].set_instance_color(st.floor_slots[fi], TEAM_COLORS[tm].darkened(0.25))
		for bx in boxes:
			if bx.frozen:
				bx.frozen = false
				ps.body_set_mode(bx.rid, PhysicsServer3D.BODY_MODE_RIGID)
				ps.body_set_param(bx.rid, PhysicsServer3D.BODY_PARAM_MASS, 1.0)
				b.body_dynamic[bx.idx] = 1


# ===========================================================================
# 8. HAVOK RAGDOLL (#77..#78)
# ===========================================================================
static func _spawn_ragdoll(b, shapes: Dictionary, origin: Vector3, init_vel: Vector3, hue: float, yaw: float = 0.0) -> RID:
	# 1:1 parity with PhysicsTests pbHavokDemoCommon.h::createHavokRagdoll
	# (11 dynamic capsules + 6 spherical + 4 revolute hinge knees/elbows + yaw orientation)
	var ps := PhysicsServer3D
	var col_body := Color.from_hsv(hue, 0.62, 0.90)
	var col_limb := Color.from_hsv(hue, 0.45, 0.78)
	var col_head := Color(0.95, 0.80, 0.68)
	var rw := Basis(Vector3.UP, yaw)
	var rot_h := rw * Basis(Vector3.FORWARD, PI * 0.5)

	var pel: int = b._add_body(shapes.pel, Transform3D(rot_h, origin + rw * Vector3(0, 0.96, 0)), true, 22.0, b.SHAPE_CAPSULE, Vector3(0.26, 0.20, 0.26), col_body, 0.55, 0.05, 0.08, 0.35)
	var tor: int = b._add_body(shapes.tor, Transform3D(rw,    origin + rw * Vector3(0, 1.32, 0)), true, 24.0, b.SHAPE_CAPSULE, Vector3(0.33, 0.28, 0.33), col_body, 0.55, 0.05, 0.08, 0.35)
	var hed: int = b._add_body(shapes.hed, Transform3D(rw,    origin + rw * Vector3(0, 1.72, 0)), true, 5.0,  b.SHAPE_SPHERE,  Vector3(0.26, 0.26, 0.26), col_head, 0.55, 0.05, 0.08, 0.35)
	var lth: int = b._add_body(shapes.th,  Transform3D(rw,    origin + rw * Vector3(-0.11, 0.67, 0)), true, 6.5, b.SHAPE_CAPSULE, Vector3(0.17, 0.21, 0.17), col_limb, 0.55, 0.05, 0.08, 0.35)
	var rth: int = b._add_body(shapes.th,  Transform3D(rw,    origin + rw * Vector3( 0.11, 0.67, 0)), true, 6.5, b.SHAPE_CAPSULE, Vector3(0.17, 0.21, 0.17), col_limb, 0.55, 0.05, 0.08, 0.35)
	var lcf: int = b._add_body(shapes.cf,  Transform3D(rw,    origin + rw * Vector3(-0.11, 0.25, 0)), true, 4.5, b.SHAPE_CAPSULE, Vector3(0.14, 0.20, 0.14), col_limb, 0.55, 0.05, 0.08, 0.35)
	var rcf: int = b._add_body(shapes.cf,  Transform3D(rw,    origin + rw * Vector3( 0.11, 0.25, 0)), true, 4.5, b.SHAPE_CAPSULE, Vector3(0.14, 0.20, 0.14), col_limb, 0.55, 0.05, 0.08, 0.35)
	var lua: int = b._add_body(shapes.ua,  Transform3D(rot_h, origin + rw * Vector3(-0.35, 1.48, 0)), true, 3.0, b.SHAPE_CAPSULE, Vector3(0.124, 0.15, 0.124), col_limb, 0.55, 0.05, 0.08, 0.35)
	var rua: int = b._add_body(shapes.ua,  Transform3D(rot_h, origin + rw * Vector3( 0.35, 1.48, 0)), true, 3.0, b.SHAPE_CAPSULE, Vector3(0.124, 0.15, 0.124), col_limb, 0.55, 0.05, 0.08, 0.35)
	var lfa: int = b._add_body(shapes.fa,  Transform3D(rot_h, origin + rw * Vector3(-0.66, 1.48, 0)), true, 2.0, b.SHAPE_CAPSULE, Vector3(0.104, 0.14, 0.104), col_head, 0.55, 0.05, 0.08, 0.35)
	var rfa: int = b._add_body(shapes.fa,  Transform3D(rot_h, origin + rw * Vector3( 0.66, 1.48, 0)), true, 2.0, b.SHAPE_CAPSULE, Vector3(0.104, 0.14, 0.104), col_head, 0.55, 0.05, 0.08, 0.35)

	var r_pel: RID = b.body_rids[pel]; var r_tor: RID = b.body_rids[tor]; var r_hed: RID = b.body_rids[hed]
	var r_lth: RID = b.body_rids[lth]; var r_rth: RID = b.body_rids[rth]
	var r_lcf: RID = b.body_rids[lcf]; var r_rcf: RID = b.body_rids[rcf]
	var r_lua: RID = b.body_rids[lua]; var r_rua: RID = b.body_rids[rua]
	var r_lfa: RID = b.body_rids[lfa]; var r_rfa: RID = b.body_rids[rfa]

	# 6 Spherical joints (spine, neck, hips, shoulders) + 4 Revolute Hinge joints (knees, elbows)
	b._add_pin_joint(r_pel, r_tor, origin + rw * Vector3(0, 1.09, 0))
	b._add_pin_joint(r_tor, r_hed, origin + rw * Vector3(0, 1.59, 0))
	b._add_pin_joint(r_pel, r_lth, origin + rw * Vector3(-0.11, 0.88, 0))
	b._add_pin_joint(r_pel, r_rth, origin + rw * Vector3( 0.11, 0.88, 0))
	b._add_hinge_joint(r_lth, r_lcf, origin + rw * Vector3(-0.11, 0.46, 0), rw * Vector3.RIGHT)
	b._add_hinge_joint(r_rth, r_rcf, origin + rw * Vector3( 0.11, 0.46, 0), rw * Vector3.RIGHT)
	b._add_pin_joint(r_tor, r_lua, origin + rw * Vector3(-0.19, 1.48, 0))
	b._add_pin_joint(r_tor, r_rua, origin + rw * Vector3( 0.19, 1.48, 0))
	b._add_hinge_joint(r_lua, r_lfa, origin + rw * Vector3(-0.50, 1.48, 0), rw * Vector3.UP)
	b._add_hinge_joint(r_rua, r_rfa, origin + rw * Vector3( 0.50, 1.48, 0), rw * Vector3.UP)

	if init_vel.length_squared() > 1e-4:
		for rid in [r_pel, r_tor, r_hed, r_lth, r_rth, r_lcf, r_rcf, r_lua, r_rua, r_lfa, r_rfa]:
			ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, init_vel)
	return r_pel


static func _make_ragdoll_shapes(b) -> Dictionary:
	return {
		"pel": b._make_capsule_shape(0.13, 0.40),
		"tor": b._make_capsule_shape(0.165, 0.56),
		"hed": b._make_sphere_shape(0.13),
		"th":  b._make_capsule_shape(0.085, 0.42),
		"cf":  b._make_capsule_shape(0.07, 0.40),
		"ua":  b._make_capsule_shape(0.062, 0.30),
		"fa":  b._make_capsule_shape(0.052, 0.28),
	}


static func _build_77_ragdoll_crowd(b) -> void:
	# Exact 1:1 parity with PhysicsTests pbHavokRagdollCrowd.h (2 layers x 10x10 = 200 ragdolls, 2200 bodies)
	b._add_ground(34.0, 0.0, 0.6, 0.05)
	b._add_basket_walls(15.5, 1.8, 0.5)
	# Central 3-tier stepped pyramid + 2 perimeter deflector ramps
	b._add_body(b._make_box_shape(Vector3(5.5, 0.45, 5.5)), Transform3D(Basis.IDENTITY, Vector3(0, 0.45, 0)), false, 0.0, b.SHAPE_BOX, Vector3(11.0, 0.90, 11.0), Color(0.32, 0.38, 0.48), 0.6, 0.05)
	b._add_body(b._make_box_shape(Vector3(3.5, 0.35, 3.5)), Transform3D(Basis.IDENTITY, Vector3(0, 1.25, 0)), false, 0.0, b.SHAPE_BOX, Vector3(7.0, 0.70, 7.0), Color(0.34, 0.40, 0.50), 0.6, 0.05)
	b._add_body(b._make_box_shape(Vector3(1.8, 0.30, 1.8)), Transform3D(Basis.IDENTITY, Vector3(0, 1.90, 0)), false, 0.0, b.SHAPE_BOX, Vector3(3.6, 0.60, 3.6), Color(0.36, 0.42, 0.52), 0.6, 0.05)
	var ramp_s = b._make_box_shape(Vector3(1.2, 0.35, 7.0))
	b._add_body(ramp_s, Transform3D(Basis(Vector3.FORWARD, -0.22), Vector3(-10.0, 0.35, 0)), false, 0.0, b.SHAPE_BOX, Vector3(2.4, 0.70, 14.0), Color(0.28, 0.34, 0.44), 0.5, 0.05)
	b._add_body(ramp_s, Transform3D(Basis(Vector3.FORWARD,  0.22), Vector3( 10.0, 0.35, 0)), false, 0.0, b.SHAPE_BOX, Vector3(2.4, 0.70, 14.0), Color(0.28, 0.34, 0.44), 0.5, 0.05)
	var shapes := _make_ragdoll_shapes(b)
	var pelvises: Array = []
	for layer in range(2):
		var layer_off := -0.45 if layer == 0 else 0.45
		var layer_y := 2.6 if layer == 0 else 6.4
		for ix in range(10):
			for iz in range(10):
				var rx: float = (float(ix) - 4.5) * 2.25 + layer_off + b.rng.randf_range(-0.22, 0.22)
				var rz: float = (float(iz) - 4.5) * 2.25 + layer_off + b.rng.randf_range(-0.22, 0.22)
				var ry: float = layer_y + 0.55 * float((ix + iz + layer * 2) % 5) + b.rng.randf_range(0.0, 0.65)
				var yaw: float = b.rng.randf_range(0.0, TAU)
				var inward := Vector3(-rx * 0.16, -1.0, -rz * 0.16)
				pelvises.append(_spawn_ragdoll(b, shapes, Vector3(rx, ry, rz), inward, fmod(float(layer * 100 + ix * 10 + iz) * 0.037, 1.0), yaw))
	b.demo_state["pelvises"] = pelvises


static func _step_77_ragdoll_shockwave(b, tick: int) -> void:
	if tick != 240:
		return
	var ps := PhysicsServer3D
	for prid in b.demo_state.get("pelvises", []):
		var xf: Transform3D = ps.body_get_state(prid, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var d := xf.origin - Vector3(0, 1.0, 0)
		if d.length() < 11.0:
			var lv: Vector3 = ps.body_get_state(prid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			ps.body_set_state(prid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, lv + d.normalized() * 10.0 + Vector3(0, 7.5, 0))


static func _build_78_fast_car_ragdoll_stairs(b) -> void:
	b._add_ground(50.0)
	# Sidewalk curbs + concrete backstop
	var curb_s = b._make_box_shape(Vector3(42.0, 0.15, 2.5))
	b._add_body(curb_s, Transform3D(Basis.IDENTITY, Vector3(0, 0.15,  6.5)), false, 0.0, b.SHAPE_BOX, Vector3(84.0, 0.3, 5.0), Color(0.30, 0.34, 0.42))
	b._add_body(curb_s, Transform3D(Basis.IDENTITY, Vector3(0, 0.15, -6.5)), false, 0.0, b.SHAPE_BOX, Vector3(84.0, 0.3, 5.0), Color(0.30, 0.34, 0.42))
	b._add_body(b._make_box_shape(Vector3(1.0, 3.0, 14.0)), Transform3D(Basis.IDENTITY, Vector3(24.5, 3.0, 0)), false, 0.0, b.SHAPE_BOX, Vector3(2.0, 6.0, 28.0), Color(0.45, 0.32, 0.28))

	# 16-step staircase on -Z side
	var step_s = b._make_box_shape(Vector3(9.0, 0.17, 0.30))
	for s in range(16):
		var sy := 0.17 + float(s) * 0.34
		var sz := -8.5 - float(s) * 0.54
		b._add_body(step_s, Transform3D(Basis.IDENTITY, Vector3(2.0, sy, sz)), false, 0.0, b.SHAPE_BOX, Vector3(18.0, 0.34, 0.60), Color(0.34, 0.40, 0.52).lightened(float(s) * 0.015))
	b._add_body(b._make_box_shape(Vector3(9.0, 0.25, 2.5)), Transform3D(Basis.IDENTITY, Vector3(2.0, 16.0 * 0.34, -8.5 - 16.0 * 0.54 - 2.2)), false, 0.0, b.SHAPE_BOX, Vector3(18.0, 0.5, 5.0), Color(0.42, 0.48, 0.58))

	var shapes := _make_ragdoll_shapes(b)
	# 12 ragdolls tumbling down stairs
	for i in range(12):
		var step_i := 8 + (i % 8)
		var px := -5.0 + float(i) * 1.3
		var py := float(step_i) * 0.34 + 0.35
		var pz := -8.5 - float(step_i) * 0.54
		_spawn_ragdoll(b, shapes, Vector3(px, py, pz), Vector3(0, 0.5, 3.6 + float(i % 3) * 0.4), 0.08 + float(i) * 0.04)
	# 12 ragdolls standing in road target zone
	for i in range(12):
		var px := 4.0 + float(i % 6) * 2.4
		var pz := -1.8 + float(i / 6) * 3.6
		_spawn_ragdoll(b, shapes, Vector3(px, 0.05, pz), Vector3.ZERO, 0.52 + float(i) * 0.03)

	# 2 high-speed CCD compound cars (m=1600)
	var s_low = b._make_box_shape(Vector3(2.2, 0.36, 0.95))
	var s_cab = b._make_box_shape(Vector3(1.05, 0.32, 0.82))
	var s_nose = b._make_box_shape(Vector3(0.45, 0.20, 0.92))
	var car_rids: Array = []
	var car_pos := [Vector3(-28.0, 0.72, -1.2), Vector3(-34.0, 0.72, 1.4)]
	var car_cols := [Color(0.96, 0.24, 0.20), Color(0.18, 0.76, 0.98)]
	for ci in range(2):
		var subs: Array[Dictionary] = [
			{"shape": s_low, "local_xf": Transform3D.IDENTITY, "group": b.SHAPE_BOX, "scale": Vector3(4.4, 0.72, 1.9), "color": car_cols[ci]},
			{"shape": s_cab, "local_xf": Transform3D(Basis.IDENTITY, Vector3(-0.25, 0.62, 0)), "group": b.SHAPE_BOX, "scale": Vector3(2.1, 0.64, 1.64), "color": car_cols[ci].lightened(0.25)},
			{"shape": s_nose, "local_xf": Transform3D(Basis(Vector3.BACK, -0.35), Vector3(2.15, -0.10, 0)), "group": b.SHAPE_BOX, "scale": Vector3(0.9, 0.4, 1.84), "color": Color(0.15, 0.18, 0.24)},
		]
		var idx: int = b._add_compound_body(subs, Transform3D(Basis.IDENTITY, car_pos[ci]), true, 1600.0, 0.3, 0.05, 0.02, 0.25, true)
		car_rids.append(b.body_rids[idx])
	b.demo_state["car_rids"] = car_rids


static func _step_78_fast_cars(b, tick: int) -> void:
	var ps := PhysicsServer3D
	var cars: Array = b.demo_state.get("car_rids", [])
	if cars.size() < 2:
		return
	var dt := 1.0 / 60.0
	if tick == 15:
		ps.body_set_state(cars[0], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(42.0, 0.0, 0.0))
	elif tick > 15 and tick < 70:
		var v: Vector3 = ps.body_get_state(cars[0], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		if v.x > 10.0 and v.x < 40.0:
			ps.body_set_state(cars[0], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, v + Vector3(12.0 * dt, 0, 0))
	if tick == 120:
		ps.body_set_state(cars[1], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(48.0, 0.0, 0.0))
	elif tick > 120 and tick < 175:
		var v2: Vector3 = ps.body_get_state(cars[1], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		if v2.x > 10.0 and v2.x < 46.0:
			ps.body_set_state(cars[1], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, v2 + Vector3(14.0 * dt, 0, 0))


# ===========================================================================
# 9. HAVOK VEHICLE (#79..#80)
# ===========================================================================
static func _eval_79_terrain_y(x: float, z: float) -> float:
	var r := sqrt(x * x + z * z)
	var bank := maxf(0.0, (r - 44.0) * 0.14)
	return 0.75 * sin(x * 0.08) * cos(z * 0.08) + bank * bank * 0.35


static func _build_79_vehicle_fleet(b, root: Node3D) -> void:
	# 40x40 = 3200-tri undulating banked terrain
	var faces := PackedVector3Array()
	var n := 40
	var size := 128.0
	var dx := size / float(n)
	var grid: Array[Vector3] = []
	grid.resize((n + 1) * (n + 1))
	for iz in range(n + 1):
		for ix in range(n + 1):
			var x := -size * 0.5 + float(ix) * dx
			var z := -size * 0.5 + float(iz) * dx
			grid[iz * (n + 1) + ix] = Vector3(x, _eval_79_terrain_y(x, z), z)
	for iz in range(n):
		for ix in range(n):
			var p00 := grid[iz * (n + 1) + ix]
			var p10 := grid[iz * (n + 1) + ix + 1]
			var p01 := grid[(iz + 1) * (n + 1) + ix]
			var p11 := grid[(iz + 1) * (n + 1) + ix + 1]
			faces.append(p00); faces.append(p10); faces.append(p11)
			faces.append(p00); faces.append(p11); faces.append(p01)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.85, 0.05)
	b._add_visual_mesh(root, faces, Color(0.18, 0.25, 0.34))

	# 4 jump ramps + 64 obstacle crates
	var ramp_s = b._make_box_shape(Vector3(3.0, 0.25, 4.0))
	for rp in [[Vector3(22, 0.9, 0), 0.0], [Vector3(-22, 0.9, 0), PI], [Vector3(0, 0.9, 22), PI * 0.5], [Vector3(0, 0.9, -22), -PI * 0.5]]:
		var rot = Basis(Vector3.UP, rp[1]) * Basis(Vector3.RIGHT, -0.22)
		var pos: Vector3 = rp[0]
		pos.y = _eval_79_terrain_y(pos.x, pos.z) + 0.6
		b._add_body(ramp_s, Transform3D(rot, pos), false, 0.0, b.SHAPE_BOX, Vector3(6.0, 0.5, 8.0), Color(0.92, 0.58, 0.22))
	var cr_s = b._make_box_shape(Vector3(0.45, 0.45, 0.45))
	for i in range(64):
		var a := TAU * float(i) / 64.0
		var rad := 12.0 + float(i % 4) * 9.5
		var cx := cos(a) * rad; var cz := sin(a) * rad
		b._add_body(cr_s, Transform3D(Basis.IDENTITY, Vector3(cx, _eval_79_terrain_y(cx, cz) + 0.6, cz)), true, 18.0, b.SHAPE_BOX, Vector3(0.9, 0.9, 0.9), Color(0.86, 0.68, 0.34))

	# 64 autonomous raycast-suspension compound cars in 3 concentric rings
	var s_low = b._make_box_shape(Vector3(0.98, 0.30, 1.95))
	var s_cab = b._make_box_shape(Vector3(0.80, 0.28, 0.92))
	var fleet: Array = []
	var ring_r := [16.0, 26.5, 37.0]
	var ring_cnt := [16, 22, 26]
	var ci := 0
	for ri in range(3):
		var rad: float = ring_r[ri]
		var cnt: int = ring_cnt[ri]
		var dir_sign := 1.0 if (ri % 2 == 0) else -1.0
		for k in range(cnt):
			var ang := TAU * float(k) / float(cnt)
			var cx := cos(ang) * rad; var cz := sin(ang) * rad
			var cy := _eval_79_terrain_y(cx, cz) + 0.95
			var fwd := Vector3(-sin(ang) * dir_sign, 0.0, cos(ang) * dir_sign).normalized()
			var yaw := atan2(fwd.x, fwd.z)
			var col := Color.from_hsv(fmod(float(ci) * 0.061, 1.0), 0.78, 0.95)
			var subs: Array[Dictionary] = [
				{"shape": s_low, "local_xf": Transform3D.IDENTITY, "group": b.SHAPE_BOX, "scale": Vector3(1.96, 0.60, 3.90), "color": col},
				{"shape": s_cab, "local_xf": Transform3D(Basis.IDENTITY, Vector3(0, 0.52, -0.2)), "group": b.SHAPE_BOX, "scale": Vector3(1.60, 0.56, 1.84), "color": col.lightened(0.28)},
			]
			var idx: int = b._add_compound_body(subs, Transform3D(Basis(Vector3.UP, yaw), Vector3(cx, cy, cz)), true, 1100.0, 0.25, 0.05, 0.04, 0.35)
			fleet.append({"rid": b.body_rids[idx], "ring_r": rad, "dir": dir_sign, "target_spd": 13.0 + float(ci % 5) * 1.6, "phase": float(ci) * 0.37})
			ci += 1
	b.demo_state["fleet"] = fleet


static func _step_79_vehicle_fleet(b, tick: int) -> void:
	var ps := PhysicsServer3D
	var dss = ps.space_get_direct_state(b.space_rid)
	var fleet: Array = b.demo_state.get("fleet", [])
	var dt := 1.0 / 60.0
	var q := PhysicsRayQueryParameters3D.new()
	var hardpoints := [Vector3(-0.92, -0.20, 1.32), Vector3(0.92, -0.20, 1.32), Vector3(-0.92, -0.20, -1.32), Vector3(0.92, -0.20, -1.32)]
	var t_sec := float(tick) * dt
	var hits := 0
	for car in fleet:
		var rid: RID = car.rid
		var xf: Transform3D = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var lv: Vector3 = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		var av: Vector3 = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
		var pos := xf.origin
		var up := xf.basis.y
		var fwd := xf.basis.z
		var right := xf.basis.x

		# Orbit lookahead steering
		var ang = atan2(pos.z, pos.x) + float(car.dir) * 0.22
		var tr = float(car.ring_r) + sin(t_sec * 0.6 + float(car.phase)) * 2.2
		var target_pt := Vector3(cos(ang) * tr, pos.y, sin(ang) * tr)
		var to_tgt := (target_pt - pos); to_tgt.y = 0.0
		var desired := to_tgt.normalized() if to_tgt.length_squared() > 0.01 else fwd
		var steer_err := clampf(right.dot(desired), -0.6, 0.6)

		var total_f := Vector3.ZERO
		var total_t := Vector3.ZERO
		var grounded := 0
		if dss != null:
			for hp in hardpoints:
				var wp: Vector3 = xf * (hp as Vector3)
				q.from = wp
				q.to = wp - up * 0.85
				q.exclude = [rid]
				var res := dss.intersect_ray(q)
				if not res.is_empty():
					grounded += 1
					hits += 1
					var dist: float = wp.distance_to(res.position as Vector3)
					var comp := maxf(0.0, 0.85 - dist)
					var r_arm: Vector3 = wp - pos
					var pt_v := lv + av.cross(r_arm)
					var susp_f := clampf(comp * 36000.0 - pt_v.dot(up) * 4200.0, 0.0, 22000.0)
					var f_w := up * susp_f
					# Lateral grip + AWD cruise drive
					var lat_spd := pt_v.dot(right)
					f_w += right * clampf(-lat_spd * 2200.0, -1.4 * susp_f, 1.4 * susp_f)
					var fwd_spd := pt_v.dot(fwd)
					f_w += fwd * clampf((float(car.target_spd) - fwd_spd) * 1400.0, -4000.0, 6200.0)
					total_f += f_w
					total_t += r_arm.cross(f_w)
		if grounded > 0:
			total_t += up * (steer_err * 3800.0)
		elif up.y < 0.35:
			total_t += up.cross(Vector3.UP) * 6000.0
		var new_lv := lv + (total_f / 1100.0) * dt
		if new_lv.length() > 34.0:
			new_lv = new_lv.normalized() * 34.0
		var new_av := av + (total_t / 1500.0) * dt
		if new_av.length() > 5.5:
			new_av = new_av.normalized() * 5.5
		ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, new_lv)
		ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, new_av)
	b.last_ray_hits = hits


static func _build_80_articulated_trucks(b) -> void:
	# Exact 1:1 parity with PhysicsTests pbHavokArticulatedTrucks.h:
	# 16 articulated 10-wheel trucks driving OUTWARD along +-Z over speed bumps, torsion moguls, bridge ramps, inside retaining walls
	var road_s = b._make_box_shape(Vector3(75.0, 0.5, 95.0))
	b._add_body(road_s, Transform3D(Basis.IDENTITY, Vector3(0, -0.5, 0)), false, 0.0, b.SHAPE_BOX, Vector3(150.0, 1.0, 190.0), Color(0.22, 0.25, 0.30), 1.0, 0.05)
	var wall_z = b._make_box_shape(Vector3(75.0, 3.5, 1.0))
	var wall_x = b._make_box_shape(Vector3(1.0, 3.5, 92.0))
	b._add_body(wall_z, Transform3D(Basis.IDENTITY, Vector3(0, 3.0, 92.0)), false, 0.0, b.SHAPE_BOX, Vector3(150.0, 7.0, 2.0), Color(0.36, 0.38, 0.44), 0.4, 0.2)
	b._add_body(wall_z, Transform3D(Basis.IDENTITY, Vector3(0, 3.0, -92.0)), false, 0.0, b.SHAPE_BOX, Vector3(150.0, 7.0, 2.0), Color(0.36, 0.38, 0.44), 0.4, 0.2)
	b._add_body(wall_x, Transform3D(Basis.IDENTITY, Vector3(-74.0, 3.0, 0)), false, 0.0, b.SHAPE_BOX, Vector3(2.0, 7.0, 184.0), Color(0.36, 0.38, 0.44), 0.4, 0.2)
	b._add_body(wall_x, Transform3D(Basis.IDENTITY, Vector3(74.0, 3.0, 0)), false, 0.0, b.SHAPE_BOX, Vector3(2.0, 7.0, 184.0), Color(0.36, 0.38, 0.44), 0.4, 0.2)

	var mogul_s = b._make_box_shape(Vector3(1.4, 0.14, 1.05))
	var ramp_slope_s = b._make_box_shape(Vector3(68.0, 0.22, 4.8))
	var ramp_top_s = b._make_box_shape(Vector3(68.0, 0.22, 2.2))
	for dir_s in [-1.0, 1.0]:
		for k in range(5):
			var h := 0.14 + 0.03 * float(k % 3)
			var bump_s = b._make_box_shape(Vector3(68.0, h * 0.5, 0.65))
			b._add_body(bump_s, Transform3D(Basis.IDENTITY, Vector3(0, h * 0.4, dir_s * (18.0 + float(k) * 9.0))), false, 0.0, b.SHAPE_BOX, Vector3(136.0, h, 1.30), Color(0.92, 0.72, 0.22), 0.9, 0.05)
		for k in range(4):
			var side := -1.45 if (k % 2 == 0) else 1.45
			for lane in range(8):
				var lx := (float(lane) - 3.5) * 14.0 + side
				b._add_body(mogul_s, Transform3D(Basis.IDENTITY, Vector3(lx, 0.13, dir_s * (22.5 + float(k) * 9.0))), false, 0.0, b.SHAPE_BOX, Vector3(2.8, 0.28, 2.1), Color(0.45, 0.52, 0.64), 0.9, 0.05)
		var zr: float = dir_s * 68.0
		b._add_body(ramp_slope_s, Transform3D(Basis(Vector3.RIGHT, -dir_s * 0.18), Vector3(0, 0.55, zr - dir_s * 4.5)), false, 0.0, b.SHAPE_BOX, Vector3(136.0, 0.44, 9.6), Color(0.32, 0.36, 0.42), 0.95, 0.05)
		b._add_body(ramp_top_s, Transform3D(Basis.IDENTITY, Vector3(0, 0.95, zr)), false, 0.0, b.SHAPE_BOX, Vector3(136.0, 0.44, 4.4), Color(0.32, 0.36, 0.42), 0.95, 0.05)
		b._add_body(ramp_slope_s, Transform3D(Basis(Vector3.RIGHT, dir_s * 0.18), Vector3(0, 0.55, zr + dir_s * 4.5)), false, 0.0, b.SHAPE_BOX, Vector3(136.0, 0.44, 9.6), Color(0.32, 0.36, 0.42), 0.95, 0.05)

	var s_bed = b._make_box_shape(Vector3(0.96, 0.28, 2.55))
	var s_cab = b._make_box_shape(Vector3(0.98, 0.72, 1.05))
	var s_trl = b._make_box_shape(Vector3(1.02, 0.82, 3.35))
	var s_whl = b._make_cylinder_convex_shape(0.48, 0.34, 12)
	var rot_w := Basis(Vector3.FORWARD, PI * 0.5)

	var trucks: Array = []
	for row in range(2):
		var dir_z := -1.0 if row == 0 else 1.0
		for lane in range(8):
			var tx := (float(lane) - 3.5) * 14.0
			var tz := dir_z * 10.5
			var col := Color.from_hsv(float(row * 8 + lane) / 16.0, 0.72, 0.92)
			var subs: Array[Dictionary] = [
				{"shape": s_bed, "local_xf": Transform3D.IDENTITY, "group": b.SHAPE_BOX, "scale": Vector3(1.92, 0.56, 5.10), "color": col},
				{"shape": s_cab, "local_xf": Transform3D(Basis.IDENTITY, Vector3(0, 0.90, dir_z * 1.15)), "group": b.SHAPE_BOX, "scale": Vector3(1.96, 1.44, 2.10), "color": col.lightened(0.2)},
			]
			var tr_idx: int = b._add_compound_body(subs, Transform3D(Basis.IDENTITY, Vector3(tx, 0.92, tz)), true, 2200.0, 0.45, 0.05, 0.03, 0.25)
			var tr_rid: RID = b.body_rids[tr_idx]
			var drive_wheels: Array = []
			for az in [1.75 * dir_z, -0.75 * dir_z, -1.85 * dir_z]:
				for sx in [-1.32, 1.32]:
					var wp := Vector3(tx + sx, 0.52, tz + az)
					var widx: int = b._add_body(s_whl, Transform3D(rot_w, wp), true, 55.0, b.SHAPE_CYLINDER, Vector3(0.96, 0.34, 0.96), Color(0.16, 0.18, 0.22), 1.15, 0.05, 0.02, 0.04)
					b._add_hinge_joint(tr_rid, b.body_rids[widx], wp, Vector3.RIGHT, 0.16, true)
					drive_wheels.append(b.body_rids[widx])
			# Trailer + 4 wheels (clean clearance behind tractor, matching pbHavokArticulatedTrucks.h)
			var trl_z := tz - dir_z * 6.45
			var trl_idx: int = b._add_body(s_trl, Transform3D(Basis.IDENTITY, Vector3(tx, 1.48, trl_z)), true, 1800.0, b.SHAPE_BOX, Vector3(2.04, 1.64, 6.70), Color(0.84, 0.88, 0.92), 0.45, 0.05, 0.03, 0.22)
			var trl_rid: RID = b.body_rids[trl_idx]
			b._add_pin_joint(tr_rid, trl_rid, Vector3(tx, 1.05, tz - dir_z * 2.75), true)
			for az in [-7.65 * dir_z, -8.80 * dir_z]:
				for sx in [-1.32, 1.32]:
					var wp := Vector3(tx + sx, 0.52, tz + az)
					var widx: int = b._add_body(s_whl, Transform3D(rot_w, wp), true, 55.0, b.SHAPE_CYLINDER, Vector3(0.96, 0.34, 0.96), Color(0.16, 0.18, 0.22), 1.15, 0.05, 0.02, 0.04)
					b._add_hinge_joint(trl_rid, b.body_rids[widx], wp, Vector3.RIGHT, 0.16, true)
			trucks.append({"tractor": tr_rid, "wheels": drive_wheels, "dir_z": dir_z})
	b.demo_state["trucks"] = trucks


static func _step_80_articulated_trucks(b, _tick: int) -> void:
	var ps := PhysicsServer3D
	var dt := 1.0 / float(max(Engine.physics_ticks_per_second, 1))
	var spin_alpha := clampf(18.0 * dt, 0.0, 1.0)
	for tr in b.demo_state.get("trucks", []):
		var dir_z: float = tr.dir_z
		var target_spin := dir_z * 40.0
		for wrid in tr.wheels:
			var wxf: Transform3D = ps.body_get_state(wrid, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var w: Vector3 = ps.body_get_state(wrid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
			var axle := wxf.basis.y
			var cur_spin := w.dot(axle)
			var delta_spin := clampf((target_spin - cur_spin) * spin_alpha, -10.0, 10.0)
			ps.body_set_state(wrid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, w + axle * delta_spin)
		var txf: Transform3D = ps.body_get_state(tr.tractor, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var tlv: Vector3 = ps.body_get_state(tr.tractor, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		if txf.origin.y < 3.0 and txf.basis.y.y > 0.5:
			var fwd := txf.basis.z * dir_z
			fwd.y = 0.0
			var flen := fwd.length()
			if flen > 0.1:
				fwd /= flen
				var cur_spd := tlv.dot(fwd)
				if cur_spd < 16.5:
					var boost := clampf((16.5 - cur_spd) * 2.4, 0.0, 14.0) * dt
					ps.body_set_state(tr.tractor, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, tlv + fwd * boost)


# ===========================================================================
# 10. HAVOK CHARACTER (#81..#82)
# ===========================================================================
static func _eval_81_flatland(ix: int, iz: int, k_side: int) -> float:
	if ix == 0 or iz == 0 or ix == k_side - 1 or iz == k_side - 1:
		return 3.4
	var fi := float(ix)
	var fj := float(iz)
	var wave := cos(0.2 * (fj + fi)) + 0.5 * sin(0.4 * fi)
	var w2 := wave * wave
	return 0.28 * w2 * w2 * w2


static func _build_81_character_crowd(b, root: Node3D) -> void:
	# Exact 1:1 parity with PhysicsTests pbHavokCharacterCrowd.h (50x50 evalFlatLand 4802-tri mesh + 1024 ground rays/step)
	var k_side := 50
	var k_cell := 1.9
	var k_half := 0.5 * float(k_side - 1) * k_cell
	var grid: Array[Vector3] = []
	grid.resize(k_side * k_side)
	for iz in range(k_side):
		var z := -k_half + float(iz) * k_cell
		for ix in range(k_side):
			var x := -k_half + float(ix) * k_cell
			grid[iz * k_side + ix] = Vector3(x, _eval_81_flatland(ix, iz, k_side), z)
	var faces := PackedVector3Array()
	for iz in range(k_side - 1):
		for ix in range(k_side - 1):
			var p00 := grid[iz * k_side + ix]
			var p10 := grid[iz * k_side + ix + 1]
			var p01 := grid[(iz + 1) * k_side + ix]
			var p11 := grid[(iz + 1) * k_side + ix + 1]
			faces.append(p00); faces.append(p10); faces.append(p11)
			faces.append(p00); faces.append(p11); faces.append(p01)
	var ms = b._make_concave_mesh_shape(faces, false)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.65, 0.02)
	b._add_visual_mesh(root, faces, Color(0.18, 0.26, 0.36))
	b._add_basket_walls(k_half + 0.5, 4.5, 0.3)
	var ps_b = b._make_box_shape(Vector3(2.2, 2.2, 2.2))
	for pp in [Vector3(-14, 1.8, -14), Vector3(14, 1.8, -14), Vector3(-14, 1.8, 14), Vector3(14, 1.8, 14)]:
		b._add_body(ps_b, Transform3D(Basis.IDENTITY, pp), false, 0.0, b.SHAPE_BOX, Vector3(4.4, 4.4, 4.4), Color(0.36, 0.42, 0.54))

	var cap_s = b._make_capsule_shape(0.35, 1.8)
	var rids: Array = []
	var dirs := PackedVector3Array()
	var pillars := [Vector2(-14.0, -14.0), Vector2(14.0, -14.0), Vector2(-14.0, 14.0), Vector2(14.0, 14.0)]
	for ix in range(32):
		for iz in range(32):
			var px := (float(ix) - 15.5) * 2.25
			var pz := (float(iz) - 15.5) * 2.25
			for pp in pillars:
				var dx := px - (pp as Vector2).x
				var dz := pz - (pp as Vector2).y
				if absf(dx) < 2.9 and absf(dz) < 2.9:
					if absf(dx) >= absf(dz):
						px = (pp as Vector2).x + (3.1 if dx >= 0.0 else -3.1)
					else:
						pz = (pp as Vector2).y + (3.1 if dz >= 0.0 else -3.1)
			var gix := clampi(int((px + k_half) / k_cell), 1, k_side - 3)
			var giz := clampi(int((pz + k_half) / k_cell), 1, k_side - 3)
			var hmax := maxf(maxf(_eval_81_flatland(gix, giz, k_side), _eval_81_flatland(gix + 1, giz, k_side)), maxf(_eval_81_flatland(gix, giz + 1, k_side), _eval_81_flatland(gix + 1, giz + 1, k_side)))
			var col := Color.from_hsv(fmod(float(ix * 32 + iz) * 0.013, 1.0), 0.72, 0.94)
			var idx: int = b._add_body(cap_s, Transform3D(Basis.IDENTITY, Vector3(px, hmax + 1.25, pz)), true, 80.0, b.SHAPE_CAPSULE, Vector3(0.7, 0.9, 0.7), col, 0.05, 0.0)
			rids.append(b.body_rids[idx])
			var a = b.rng.randf_range(0, TAU)
			dirs.append(Vector3(cos(a), 0, sin(a)))
	var ray_from := PackedVector3Array(); ray_from.resize(rids.size())
	var ray_to := PackedVector3Array(); ray_to.resize(rids.size())
	b.demo_state["char_rids"] = rids
	b.demo_state["char_dirs"] = dirs
	b.demo_state["char_ray_from"] = ray_from
	b.demo_state["char_ray_to"] = ray_to


static func _step_81_character_crowd(b, tick: int) -> void:
	var ps := PhysicsServer3D
	var rids: Array = b.demo_state.get("char_rids", [])
	var dirs: PackedVector3Array = b.demo_state.get("char_dirs", PackedVector3Array())
	var ray_from: PackedVector3Array = b.demo_state.get("char_ray_from", PackedVector3Array())
	var ray_to: PackedVector3Array = b.demo_state.get("char_ray_to", PackedVector3Array())
	var gather := sin(float(tick) * 0.015) > 0.0
	for i in range(rids.size()):
		var rid: RID = rids[i]
		var xf: Transform3D = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var p := xf.origin
		ray_from[i] = Vector3(p.x, p.y - 0.93, p.z)
		ray_to[i] = Vector3(p.x, p.y - 1.38, p.z)
		var d := dirs[i]
		if absf(p.x) > 36.0: d.x = -signf(p.x)
		if absf(p.z) > 36.0: d.z = -signf(p.z)
		dirs[i] = d
		var wish := (-Vector3(p.x, 0, p.z).normalized() * 0.5 + d * 0.5).normalized() if gather else d
		var lv: Vector3 = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		var vy := 5.2 if ((tick + i * 7) % 140 == 0 and p.y < 3.0) else lv.y
		ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(lerpf(lv.x, wish.x * 4.8, 0.18), vy, lerpf(lv.z, wish.z * 4.8, 0.18)))
		ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		if xf.basis.y.y < 0.98:
			ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, p))
	b.demo_state["char_dirs"] = dirs
	b.demo_state["char_ray_from"] = ray_from
	b.demo_state["char_ray_to"] = ray_to
	b.last_ray_hits = b._run_batch_rays(ray_from, ray_to)


static func _build_82_character_stairs_sweepers(b) -> void:
	b._add_ground(38.0)
	b._add_basket_walls(34.0, 3.0, 0.5)
	# 4 parallel staircases (gentle, standard, steep, irregular)
	var stair_cfgs := [
		[-21.0, 10, 0.20, 0.58, false],
		[-12.5, 12, 0.26, 0.46, false],
		[ -4.0, 14, 0.32, 0.38, false],
		[  4.5, 14, 0.26, 0.42, true],
	]
	for sc in stair_cfgs:
		var sx: float = sc[0]; var nsteps: int = sc[1]; var rise: float = sc[2]; var run: float = sc[3]; var irreg: bool = sc[4]
		var z_cur := -12.0
		var y_cur := 0.0
		for s in range(nsteps):
			var r_s := rise * (0.78 if (irreg and (s & 1) == 1) else (1.22 if irreg else 1.0))
			var d_s := run * (1.20 if (irreg and (s & 1) == 1) else 1.0)
			y_cur += r_s
			var st_s = b._make_box_shape(Vector3(3.0, y_cur * 0.5, d_s * 0.5))
			b._add_body(st_s, Transform3D(Basis.IDENTITY, Vector3(sx, y_cur * 0.5, z_cur + d_s * 0.5)), false, 0.0, b.SHAPE_BOX, Vector3(6.0, y_cur, d_s), Color(0.32, 0.40, 0.54).lightened(float(s) * 0.015))
			z_cur += d_s
		b._add_body(b._make_box_shape(Vector3(3.0, y_cur * 0.5, 2.0)), Transform3D(Basis.IDENTITY, Vector3(sx, y_cur * 0.5, z_cur + 2.0)), false, 0.0, b.SHAPE_BOX, Vector3(6.0, y_cur, 4.0), Color(0.40, 0.48, 0.60))

	# 3 sloped ramps (18, 32, 46 deg)
	var ramp_s = b._make_box_shape(Vector3(2.6, 0.15, 5.5))
	var ramp_degs := [18.0, 32.0, 46.0]
	var ramp_xs := [13.5, 20.0, 26.5]
	for ri in range(3):
		var rad := deg_to_rad(ramp_degs[ri])
		var col := Color(0.24, 0.78, 0.52) if ri < 2 else Color(0.92, 0.34, 0.28)
		b._add_body(ramp_s, Transform3D(Basis(Vector3.RIGHT, -rad), Vector3(ramp_xs[ri], 2.2, -5.0)), false, 0.0, b.SHAPE_BOX, Vector3(5.2, 0.3, 11.0), col)

	# 2 rotating kinematic sweeper bars
	var sw_s = b._make_box_shape(Vector3(7.5, 0.45, 0.35))
	var sw1: int = b._add_body(sw_s, Transform3D(Basis.IDENTITY, Vector3(-10.0, 0.85, 15.0)), false, 0.0, b.SHAPE_BOX, Vector3(15.0, 0.9, 0.7), Color(0.96, 0.38, 0.22), 0.3, 0.2, 0.0, 0.0, 1, 1, false, true)
	var sw2: int = b._add_body(sw_s, Transform3D(Basis.IDENTITY, Vector3( 12.0, 0.85, 15.0)), false, 0.0, b.SHAPE_BOX, Vector3(15.0, 0.9, 0.7), Color(0.96, 0.38, 0.22), 0.3, 0.2, 0.0, 0.0, 1, 1, false, true)

	# 12 heavy obstacles (6 spheres + 6 boxes)
	var obs_rids: Array = []
	var sp_o = b._make_sphere_shape(0.85)
	var bx_o = b._make_box_shape(Vector3(0.75, 0.75, 0.75))
	for i in range(6):
		var sidx: int = b._add_body(sp_o, Transform3D(Basis.IDENTITY, Vector3(-18.0 + float(i) * 7.0, 1.2, 12.0)), true, 260.0, b.SHAPE_SPHERE, Vector3(1.7, 1.7, 1.7), Color(0.92, 0.68, 0.22))
		var bidx: int = b._add_body(bx_o, Transform3D(Basis.IDENTITY, Vector3(-15.0 + float(i) * 6.5, 1.2, 18.0)), true, 320.0, b.SHAPE_BOX, Vector3(1.5, 1.5, 1.5), Color(0.78, 0.42, 0.24))
		obs_rids.append(b.body_rids[sidx]); obs_rids.append(b.body_rids[bidx])

	# 48 capsule characters
	var cap_s = b._make_capsule_shape(0.32, 1.7)
	var chars: Array = []
	for i in range(48):
		var pos := Vector3.ZERO
		var role := 0
		if i < 24:
			var lane := i % 4
			pos = Vector3(stair_cfgs[lane][0] + float((i / 4) % 3 - 1) * 1.4, 1.2, -14.5 - float(i / 12) * 1.6)
			role = 0
		elif i < 36:
			var rlane := (i - 24) % 3
			pos = Vector3(ramp_xs[rlane] + float((i / 3) % 2 - 0.5) * 1.5, 1.2, -11.5)
			role = 1
		else:
			var a := TAU * float(i - 36) / 12.0
			pos = Vector3(cos(a) * 14.0, 1.2, 15.0 + sin(a) * 6.0)
			role = 2
		var cidx: int = b._add_body(cap_s, Transform3D(Basis.IDENTITY, pos), true, 75.0, b.SHAPE_CAPSULE, Vector3(0.64, 0.85, 0.64), Color.from_hsv(float(i) / 48.0, 0.76, 0.95), 0.05, 0.0)
		chars.append({"rid": b.body_rids[cidx], "role": role, "dir": 1.0})
	b.demo_state["sw1"] = b.body_rids[sw1]
	b.demo_state["sw2"] = b.body_rids[sw2]
	b.demo_state["obs"] = obs_rids
	b.demo_state["chars"] = chars


static func _step_82_character_stairs_sweepers(b, tick: int) -> void:
	var ps := PhysicsServer3D
	var st: Dictionary = b.demo_state
	var t := float(tick) / 60.0
	ps.body_set_state(st.sw1, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis(Vector3.UP,  t * 1.35), Vector3(-10.0, 0.85, 15.0)))
	ps.body_set_state(st.sw2, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis(Vector3.UP, -t * 1.45), Vector3( 12.0, 0.85, 15.0)))
	for orid in st.obs:
		var lv: Vector3 = ps.body_get_state(orid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		if lv.length_squared() < 1.44:
			var a = b.rng.randf_range(0, TAU)
			ps.body_set_state(orid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(cos(a) * 4.5, lv.y, sin(a) * 4.5))

	var dss = ps.space_get_direct_state(b.space_rid)
	var q := PhysicsRayQueryParameters3D.new()
	for ch in st.chars:
		var rid: RID = ch.rid
		var xf: Transform3D = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var p := xf.origin
		var lv: Vector3 = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		var wish := Vector3.ZERO
		if ch.role <= 1:
			if p.z > 6.0: ch.dir = -1.0
			elif p.z < -15.0: ch.dir = 1.0
			wish = Vector3(0, 0, float(ch.dir))
		else:
			var rel := Vector3(p.x, 0, p.z - 15.0)
			wish = Vector3(-rel.z, 0, rel.x).normalized() if rel.length_squared() > 0.1 else Vector3.RIGHT
		var vy := lv.y
		# 2-stage stair step-up probe
		if dss != null and wish.length_squared() > 0.1:
			q.exclude = [rid]
			var foot_y := p.y - 0.85
			q.from = Vector3(p.x, foot_y + 0.14, p.z)
			q.to = q.from + wish * 0.75
			var hit_f := dss.intersect_ray(q)
			if not hit_f.is_empty() and absf((hit_f.normal as Vector3).y) < 0.35:
				q.from = Vector3(p.x, foot_y + 0.56, p.z) + wish * 0.52
				q.to = Vector3(p.x, foot_y - 0.05, p.z) + wish * 0.52
				var hit_t := dss.intersect_ray(q)
				if not hit_t.is_empty() and (hit_t.normal as Vector3).y > 0.80:
					var sh := (hit_t.position as Vector3).y - foot_y
					if sh > 0.04 and sh <= 0.45:
						vy = maxf(vy, clampf(sqrt(2.0 * 10.5 * (sh + 0.10)), 2.4, 4.8))
		ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(lerpf(lv.x, wish.x * 4.2, 0.2), vy, lerpf(lv.z, wish.z * 4.2, 0.2)))
		ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		if xf.basis.y.y < 0.98:
			ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, p))


# ===========================================================================
# 11. HAVOK DESTRUCTION (#83, #84, #85 FIXED)
# ===========================================================================
static func _spawn_scheduled_projectiles(b, tick: int, root: Node3D) -> void:
	var ps := PhysicsServer3D
	for proj in b.projectile_schedule:
		if not proj.fired and tick >= int(proj.tick):
			proj.fired = true
			var r = float(proj.radius)
			var sp_s = b._make_sphere_shape(r)
			var idx: int = b._add_body(sp_s, Transform3D(Basis.IDENTITY, proj.pos), true, float(proj.mass), b.SHAPE_SPHERE, Vector3.ONE * (r * 2.0), Color(0.98, 0.34, 0.14), 0.4, 0.1, 0.0, 0.0, 1, 1, true)
			ps.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, proj.vel)
			b._grow_multimesh_for(root, b.SHAPE_SPHERE)


static func _build_83_breakable_walls(b) -> void:
	b._add_ground(100.0)
	var bw := 0.92; var bh := 0.48; var bd := 0.48
	var bs = b._make_box_shape(Vector3(bw * 0.5, bh * 0.5, bd * 0.5))
	var cols := 20; var rows := 12
	var z_offsets := [-5.0, 0.0, 5.0]
	for w in range(3):
		var base_idx: int = b.break_bricks.size()
		var col_wall := Color.from_hsv(0.04 + 0.06 * float(w), 0.72, 0.88)
		for r in range(rows):
			for c in range(cols):
				var stagger := (bw * 0.5) if (r % 2 == 1) else 0.0
				var x := (float(c) - float(cols - 1) * 0.5) * (bw + 0.02) + stagger
				var y := bh * 0.5 + float(r) * (bh + 0.01)
				var z: float = z_offsets[w]
				var anchored := (r == 0) or (w >= 1 and (c == 0 or c == cols - 1)) or (w == 2 and r == rows - 1)
				var c_brick := col_wall.darkened(0.20 if anchored else 0.0)
				var bidx: int = b._add_body(bs, Transform3D(Basis.IDENTITY, Vector3(x, y, z)), false, 2.0, b.SHAPE_BOX, Vector3(bw, bh, bd), c_brick, 0.65, 0.02)
				b.break_bricks.append({"rid": b.body_rids[bidx], "idx": bidx, "shape": bs, "color": c_brick, "pos": Vector3(x, y, z), "half_ext": Vector3(bw * 0.5, bh * 0.5, bd * 0.5), "mass": 2.0, "anchored": anchored, "detached": false, "neighbors": PackedInt32Array()})
		for r in range(rows):
			for c in range(cols):
				var cur := base_idx + r * cols + c
				var nb: PackedInt32Array = b.break_bricks[cur].neighbors
				if c > 0: nb.append(cur - 1)
				if c + 1 < cols: nb.append(cur + 1)
				if r > 0: nb.append(cur - cols)
				if r + 1 < rows: nb.append(cur + cols)
				b.break_bricks[cur].neighbors = nb
	b.projectile_schedule = [
		{"tick": 12, "pos": Vector3(-1.5, 3.6, 16.0), "vel": Vector3(0.5, 1.0, -34.0), "radius": 1.10, "mass": 120.0, "fired": false},
		{"tick": 48, "pos": Vector3( 3.5, 4.2, 16.0), "vel": Vector3(-0.8, 0.5, -36.0), "radius": 1.15, "mass": 140.0, "fired": false},
		{"tick": 90, "pos": Vector3(-5.0, 2.8, 16.0), "vel": Vector3(1.2, 1.5, -35.0), "radius": 1.15, "mass": 130.0, "fired": false},
	]


static func _step_83_walls(b, tick: int, root: Node3D) -> void:
	_spawn_scheduled_projectiles(b, tick, root)
	var ps := PhysicsServer3D
	for i in range(b.body_rids.size()):
		if b.body_group[i] == b.SHAPE_SPHERE:
			var xf: Transform3D = ps.body_get_state(b.body_rids[i], PhysicsServer3D.BODY_STATE_TRANSFORM)
			var vel: Vector3 = ps.body_get_state(b.body_rids[i], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			if vel.length_squared() > 16.0:
				b.fracture_bricks_in_radius(xf.origin, 2.4, vel * 0.55, 24, root)


static func _build_84_building_collapse(b) -> void:
	b._add_ground(140.0)
	b._add_body(b._make_box_shape(Vector3(5.4, 0.15, 5.4)), Transform3D(Basis.IDENTITY, Vector3(0, 0.15, 0)), false, 0.0, b.SHAPE_BOX, Vector3(10.8, 0.3, 10.8), Color(0.28, 0.32, 0.38))

	var col_span := 2.6
	var col_h := 2.0
	var slab_h := 0.28
	var story_h := col_h + slab_h
	var base_y := 0.30

	var s_col = b._make_box_shape(Vector3(0.26, 0.99, 0.26))
	var s_slab = b._make_box_shape(Vector3(1.28, 0.137, 1.28))
	var s_beam_x = b._make_box_shape(Vector3(1.25, 0.18, 0.20))
	var s_beam_z = b._make_box_shape(Vector3(0.20, 0.18, 1.25))
	var s_roof = b._make_box_shape(Vector3(0.65, 0.34, 0.65))

	var floor_cols: Array = []
	for f in range(8):
		var fy := base_y + float(f) * story_h
		var f_col_indices: Array = []
		# 4x4 columns
		for ix in range(4):
			for iz in range(4):
				var x := (float(ix) - 1.5) * col_span
				var z := (float(iz) - 1.5) * col_span
				var pos := Vector3(x, fy + col_h * 0.5, z)
				var anchored := (f == 0)
				var c_col := Color(0.74, 0.78, 0.84) if not anchored else Color(0.52, 0.58, 0.66)
				var idx: int = b._add_body(s_col, Transform3D(Basis.IDENTITY, pos), false, 28.0, b.SHAPE_BOX, Vector3(0.52, 1.98, 0.52), c_col, 0.65, 0.02)
				f_col_indices.append(b.break_bricks.size())
				b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "shape": s_col, "color": c_col, "pos": pos, "half_ext": Vector3(0.26, 0.99, 0.26), "mass": 28.0, "anchored": anchored, "detached": false, "neighbors": PackedInt32Array(), "floor": f, "is_col": true})
		floor_cols.append(f_col_indices)

		# 4x4 floor slab tiles
		var sy := fy + col_h + slab_h * 0.5
		for ix in range(4):
			for iz in range(4):
				var x := (float(ix) - 1.5) * col_span
				var z := (float(iz) - 1.5) * col_span
				var pos := Vector3(x, sy, z)
				var col := Color(0.56, 0.62, 0.70).lightened(float(f) * 0.02)
				var idx: int = b._add_body(s_slab, Transform3D(Basis.IDENTITY, pos), false, 36.0, b.SHAPE_BOX, Vector3(2.56, 0.274, 2.56), col, 0.65, 0.02)
				b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "shape": s_slab, "color": col, "pos": pos, "half_ext": Vector3(1.28, 0.14, 1.28), "mass": 36.0, "anchored": false, "detached": false, "neighbors": PackedInt32Array(), "floor": f, "is_col": false})

		# 12 perimeter spandrel beams
		var by := fy + col_h - 0.16
		for k in range(3):
			var p_mid := (float(k) - 1.0) * col_span
			for side in [-1.0, 1.0]:
				var px := Vector3(p_mid, by, side * 1.5 * col_span)
				var c_bm := Color(0.26, 0.62, 0.88)
				var idx_x: int = b._add_body(s_beam_x, Transform3D(Basis.IDENTITY, px), false, 14.0, b.SHAPE_BOX, Vector3(2.50, 0.36, 0.40), c_bm, 0.6, 0.02)
				b.break_bricks.append({"rid": b.body_rids[idx_x], "idx": idx_x, "shape": s_beam_x, "color": c_bm, "pos": px, "half_ext": Vector3(1.25, 0.18, 0.20), "mass": 14.0, "anchored": false, "detached": false, "neighbors": PackedInt32Array(), "floor": f, "is_col": false})
				var pz := Vector3(side * 1.5 * col_span, by, p_mid)
				var idx_z: int = b._add_body(s_beam_z, Transform3D(Basis.IDENTITY, pz), false, 14.0, b.SHAPE_BOX, Vector3(0.40, 0.36, 2.50), c_bm, 0.6, 0.02)
				b.break_bricks.append({"rid": b.body_rids[idx_z], "idx": idx_z, "shape": s_beam_z, "color": c_bm, "pos": pz, "half_ext": Vector3(0.20, 0.18, 1.25), "mass": 14.0, "anchored": false, "detached": false, "neighbors": PackedInt32Array(), "floor": f, "is_col": false})

	# 16 roof parapet blocks
	var ry := base_y + 8.0 * story_h + 0.36
	for ix in range(4):
		for iz in range(4):
			var pos := Vector3((float(ix) - 1.5) * col_span, ry, (float(iz) - 1.5) * col_span)
			var c_rf := Color(0.86, 0.56, 0.30)
			var idx: int = b._add_body(s_roof, Transform3D(Basis.IDENTITY, pos), false, 18.0, b.SHAPE_BOX, Vector3(1.3, 0.68, 1.3), c_rf, 0.65, 0.02)
			b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "shape": s_roof, "color": c_rf, "pos": pos, "half_ext": Vector3(0.65, 0.34, 0.65), "mass": 18.0, "anchored": false, "detached": false, "neighbors": PackedInt32Array(), "floor": 7, "is_col": false})

	b.build_brick_proximity_graph(0.20)
	b.demo_state["floor_cols"] = floor_cols
	b.projectile_schedule = [
		{"tick": 18,  "pos": Vector3( 16.0,  4.2,  15.0), "vel": Vector3(-26.0, 1.5, -24.0), "radius": 1.05, "mass": 1800.0, "fired": false},
		{"tick": 65,  "pos": Vector3(-16.5,  6.8,  14.5), "vel": Vector3( 27.0, 1.2, -24.0), "radius": 1.10, "mass": 2200.0, "fired": false},
		{"tick": 155, "pos": Vector3( 17.5, 12.2,   0.5), "vel": Vector3(-32.0, 0.8,  -1.5), "radius": 1.15, "mass": 2400.0, "fired": false},
		{"tick": 245, "pos": Vector3(-17.0, 16.5, -10.0), "vel": Vector3( 30.0,-1.5,  16.0), "radius": 1.10, "mass": 2200.0, "fired": false},
	]


static func _step_84_building(b, tick: int, root: Node3D) -> void:
	_spawn_scheduled_projectiles(b, tick, root)
	var ps := PhysicsServer3D
	# Exact 1:1 parity with PhysicsTests pbHavokStructuralBuildingCollapse.h (mMaxCompoundCells=28)
	if tick == 120:
		b.fracture_bricks_in_radius(Vector3(2.8, 1.6, -2.8), 3.4, Vector3(0, 3.0, 0), 28, root)
	elif tick == 215:
		b.fracture_bricks_in_radius(Vector3(-1.8, 1.8, -2.2), 4.2, Vector3(0, 3.5, 0), 28, root)

	for i in range(b.body_rids.size()):
		if b.body_group[i] == b.SHAPE_SPHERE:
			var xf: Transform3D = ps.body_get_state(b.body_rids[i], PhysicsServer3D.BODY_STATE_TRANSFORM)
			var vel: Vector3 = ps.body_get_state(b.body_rids[i], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			if vel.length_squared() > 25.0:
				b.fracture_bricks_in_radius(xf.origin, 2.75, vel * 0.35, 28, root)

	# Structural overload check every 6 ticks: if >= 55% columns lost (<= 7 intact), shear up to 2 more!
	if tick % 6 == 0:
		var floor_cols: Array = b.demo_state.get("floor_cols", [])
		var sheared := false
		for f in range(mini(6, floor_cols.size())):
			var intact: Array = []
			for bi in floor_cols[f]:
				if not b.break_bricks[bi].detached:
					intact.append(bi)
			if intact.size() > 0 and intact.size() <= 7:
				for k in range(mini(2, intact.size())):
					b._detach_brick(b.break_bricks[intact[k]], Vector3(b.rng.randf_range(-1.5, 1.5), -1.0, b.rng.randf_range(-1.5, 1.5)))
					sheared = true
		if sheared:
			b.detach_unsupported_as_compounds(28, Vector3(0, -0.6, 0), root)


static func _build_85_arch_bridge_voronoi(b) -> void:
	# 1:1 C++ parity (pbHavokShatterTowerAndBridge.h):
	# Twin-span masonry arch bridge with full static-anchored BFS connectivity graph
	# + 4 flanking pre-fractured Voronoi ConvexHull pillars!
	b._add_ground(140.0)

	# Pre-build 6 reusable Voronoi shard ConvexPolygonShapes
	b.voronoi_shard_shapes.clear()
	b.voronoi_shard_scales.clear()
	for s_i in range(6):
		var sc := Vector3(0.76 + 0.14 * float(s_i % 3), 0.80 + 0.14 * float((s_i + 1) % 3), 0.74 + 0.14 * float((s_i + 2) % 3))
		var pts := PackedVector3Array()
		for v in b.convex_ico_verts:
			pts.append(Vector3(v.x * sc.x, v.y * sc.y, v.z * sc.z))
		b.voronoi_shard_shapes.append(b._make_convex_shape(pts))
		b.voronoi_shard_scales.append(sc)

	# Left & Right static stone bridge abutments
	var abut_s = b._make_box_shape(Vector3(2.6, 2.8, 2.8))
	b._add_body(abut_s, Transform3D(Basis.IDENTITY, Vector3(-14.2, 2.8, 0)), false, 0.0, b.SHAPE_BOX, Vector3(5.2, 5.6, 5.6), Color(0.32, 0.36, 0.44), 0.7, 0.05)
	b._add_body(abut_s, Transform3D(Basis.IDENTITY, Vector3( 14.2, 2.8, 0)), false, 0.0, b.SHAPE_BOX, Vector3(5.2, 5.6, 5.6), Color(0.32, 0.36, 0.44), 0.7, 0.05)

	var deck_y := 5.75
	var deck_hy := 0.28
	var z_rows := 3
	var z_spacing := 1.48
	var z_half := 0.72

	# 1. Central breakable pier (2 x 6 x 3 = 36 blocks, bottom row anchored)
	var pier_s = b._make_box_shape(Vector3(0.50, 0.43, z_half))
	for iy in range(6):
		var y := (float(iy) + 0.5) * 0.88
		for ix in range(2):
			var x := -0.52 if ix == 0 else 0.52
			for iz in range(z_rows):
				var z := (float(iz) - 1.0) * z_spacing
				var anchored := (iy == 0)
				var col := Color(0.56, 0.52, 0.46) if anchored else Color(0.68, 0.62, 0.54)
				var idx: int = b._add_body(pier_s, Transform3D(Basis.IDENTITY, Vector3(x, y, z)), false, 26.0, b.SHAPE_BOX, Vector3(1.00, 0.86, z_half * 2.0), col, 0.7, 0.02)
				b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "pos": Vector3(x, y, z), "half_ext": Vector3(0.50, 0.43, z_half), "mass": 26.0, "anchored": anchored, "detached": false, "neighbors": PackedInt32Array()})

	# 2. Twin curved masonry arch rings (2 x 13 x 3 = 78 rotated voussoir blocks)
	var arch_s = b._make_box_shape(Vector3(0.52, 0.40, z_half))
	var arch_centers := [-5.8, 5.8]
	var arch_r := 5.2
	var arch_segs := 13
	for a in range(2):
		var cx: float = arch_centers[a]
		for s in range(arch_segs):
			var frac := (float(s) + 0.5) / float(arch_segs)
			var theta := 0.14 * PI + frac * (0.72 * PI)
			var vx := cx - cos(theta) * arch_r
			var vy := 0.45 + sin(theta) * (arch_r * 0.92)
			var tilt := theta - PI * 0.5
			var rot := Basis(Vector3.BACK, tilt)
			var touches_abut := (a == 0 and s == 0) or (a == 1 and s == arch_segs - 1)
			var col := Color(0.84, 0.72, 0.54) if (s == 6) else Color(0.76, 0.66, 0.52)
			for iz in range(z_rows):
				var z := (float(iz) - 1.0) * z_spacing
				var idx: int = b._add_body(arch_s, Transform3D(rot, Vector3(vx, vy, z)), false, 22.0, b.SHAPE_BOX, Vector3(1.04, 0.80, z_half * 2.0), col, 0.7, 0.02)
				b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "pos": Vector3(vx, vy, z), "half_ext": Vector3(0.58, 0.48, z_half), "mass": 22.0, "anchored": touches_abut, "detached": false, "neighbors": PackedInt32Array()})

	# 3. Spandrel fill blocks connecting arch curve up to road deck
	for ix in range(-11, 12):
		if ix == 0: continue
		var x := float(ix) * 1.02
		var nc := -5.8 if x < 0.0 else 5.8
		var dx := x - nc
		var r_sq := arch_r * arch_r - dx * dx
		var arch_top := (0.45 + sqrt(r_sq) * 0.92 + 0.40) if r_sq > 0.0 else 1.0
		var gap := (deck_y - deck_hy) - arch_top
		if gap > 0.32:
			var hh := gap * 0.49
			var cy := arch_top + hh
			var abut_side := (ix <= -11 or ix >= 11)
			var sp_s = b._make_box_shape(Vector3(0.49, hh, z_half))
			for iz in range(z_rows):
				var z := (float(iz) - 1.0) * z_spacing
				var idx: int = b._add_body(sp_s, Transform3D(Basis.IDENTITY, Vector3(x, cy, z)), false, 16.0, b.SHAPE_BOX, Vector3(0.98, hh * 2.0, z_half * 2.0), Color(0.60, 0.58, 0.54), 0.7, 0.02)
				b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "pos": Vector3(x, cy, z), "half_ext": Vector3(0.50, hh + 0.05, z_half), "mass": 16.0, "anchored": abut_side, "detached": false, "neighbors": PackedInt32Array()})

	# 4. Segmented bridge road deck (22 x 3 = 66 blocks) + battlements (22 blocks) — ALL anchored via connectivity graph!
	var deck_cols := 22
	var deck_step := 23.2 / float(deck_cols)
	var deck_s = b._make_box_shape(Vector3(deck_step * 0.49, deck_hy, z_half))
	var para_s = b._make_box_shape(Vector3(deck_step * 0.46, 0.30, 0.18))
	for c in range(deck_cols):
		var x := -11.6 + (float(c) + 0.5) * deck_step
		var anchored_end := (c == 0 or c == deck_cols - 1)
		for iz in range(z_rows):
			var z := (float(iz) - 1.0) * z_spacing
			var idx: int = b._add_body(deck_s, Transform3D(Basis.IDENTITY, Vector3(x, deck_y, z)), false, 20.0, b.SHAPE_BOX, Vector3(deck_step * 0.98, deck_hy * 2.0, z_half * 2.0), Color(0.54, 0.60, 0.68), 0.68, 0.02)
			b.break_bricks.append({"rid": b.body_rids[idx], "idx": idx, "pos": Vector3(x, deck_y, z), "half_ext": Vector3(deck_step * 0.50, deck_hy + 0.04, z_half), "mass": 20.0, "anchored": anchored_end, "detached": false, "neighbors": PackedInt32Array()})
		if (c & 1) == 0:
			for side in [-1.0, 1.0]:
				var ppos := Vector3(x, deck_y + 0.58, side * 2.05)
				var pidx: int = b._add_body(para_s, Transform3D(Basis.IDENTITY, ppos), false, 8.0, b.SHAPE_BOX, Vector3(deck_step * 0.92, 0.60, 0.36), Color(0.70, 0.62, 0.52), 0.65, 0.02)
				b.break_bricks.append({"rid": b.body_rids[pidx], "idx": pidx, "pos": ppos, "half_ext": Vector3(deck_step * 0.46, 0.32, 0.25), "mass": 8.0, "anchored": anchored_end, "detached": false, "neighbors": PackedInt32Array()})

	# Build full 3D structural proximity graph so bridge stays 100% solid until hit!
	b.build_brick_proximity_graph(0.24)

	# 5. 4 flanking pre-fractured Voronoi convex-shard pillars + overhead cap lintels
	var pil_ext := Vector3(0.94, 3.2, 0.94)
	var pil_s = b._make_box_shape(pil_ext)
	var cap_s = b._make_box_shape(Vector3(1.55, 0.42, 1.55))
	for pb_pos in [Vector3(-7.5, 0, 6.2), Vector3(7.5, 0, 6.2), Vector3(-7.5, 0, -6.2), Vector3(7.5, 0, -6.2)]:
		var pcenter: Vector3 = pb_pos + Vector3(0, 3.2, 0)
		var pidx: int = b._add_body(pil_s, Transform3D(Basis.IDENTITY, pcenter), false, 0.0, b.SHAPE_BOX, pil_ext * 2.0, Color(0.78, 0.68, 0.54), 0.7, 0.02)
		var cidx: int = b._add_body(cap_s, Transform3D(Basis.IDENTITY, pb_pos + Vector3(0, 6.82, 0)), false, 0.0, b.SHAPE_BOX, Vector3(3.10, 0.84, 3.10), Color(0.46, 0.52, 0.62), 0.7, 0.02)
		b.break_pillars.append({"rid": b.body_rids[pidx], "idx": pidx, "cap_idx": cidx, "pos": pcenter, "half_ext": pil_ext, "slices_y": 12, "shattered": false})

	# 6. 8 Scheduled artillery salvos (matching C++ pbHavokShatterTowerAndBridge.h)
	b.projectile_schedule = [
		{"tick": 18,  "pos": Vector3(-7.5, 3.0,  16.0), "vel": Vector3( 0.0, 0.8, -34.0), "radius": 0.58, "mass": 220.0, "fired": false},
		{"tick": 34,  "pos": Vector3( 7.5, 3.0,  16.0), "vel": Vector3( 0.0, 0.8, -34.0), "radius": 0.58, "mass": 220.0, "fired": false},
		{"tick": 60,  "pos": Vector3( 0.0, 2.2,  15.0), "vel": Vector3( 0.0, 1.0, -36.0), "radius": 0.72, "mass": 450.0, "fired": false},
		{"tick": 100, "pos": Vector3(-5.8, 5.2,  15.0), "vel": Vector3( 0.0, 1.0, -36.0), "radius": 0.68, "mass": 380.0, "fired": false},
		{"tick": 130, "pos": Vector3( 5.8, 5.2,  15.0), "vel": Vector3( 0.0, 1.0, -36.0), "radius": 0.68, "mass": 380.0, "fired": false},
		{"tick": 175, "pos": Vector3(-7.5, 4.2, -16.0), "vel": Vector3( 0.0, 0.8,  34.0), "radius": 0.58, "mass": 240.0, "fired": false},
		{"tick": 195, "pos": Vector3( 7.5, 4.2, -16.0), "vel": Vector3( 0.0, 0.8,  34.0), "radius": 0.58, "mass": 240.0, "fired": false},
		{"tick": 235, "pos": Vector3(-10.5, 6.5, 14.5), "vel": Vector3(18.0, 1.5, -32.0), "radius": 0.78, "mass": 520.0, "fired": false},
	]


static func _step_85_arch_bridge(b, tick: int, root: Node3D) -> void:
	_spawn_scheduled_projectiles(b, tick, root)
	var ps := PhysicsServer3D
	for i in range(b.body_rids.size()):
		if b.body_group[i] == b.SHAPE_SPHERE:
			var xf: Transform3D = ps.body_get_state(b.body_rids[i], PhysicsServer3D.BODY_STATE_TRANSFORM)
			var vel: Vector3 = ps.body_get_state(b.body_rids[i], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			if vel.length_squared() > 25.0:
				# Bridge masonry BFS fracture
				b.fracture_bricks_in_radius(xf.origin, 2.35, vel * 0.40)
				# Voronoi shatter pillar impact check
				for pil in b.break_pillars:
					if not pil.shattered:
						var dx = xf.origin.x - (pil.pos as Vector3).x
						var dz = xf.origin.z - (pil.pos as Vector3).z
						if dx * dx + dz * dz <= 3.6 and xf.origin.y >= 0.0 and xf.origin.y <= 7.2:
							b._shatter_pillar(pil, xf.origin, vel * 0.35, root)


# ===========================================================================
# 12. ISMPROFILE VOXEL TERRAIN DROP & BLAST (#86..#91)
# Exact 1:1 port of FProfileLayout::Generate(1337, size) + t=1.5s radial blast
# ===========================================================================
static var _ism_layout_cache: Dictionary = {}

static func _ism_mix_hash(v: int) -> int:
	v = v & 0xFFFFFFFF
	v = (v ^ (v >> 16)) & 0xFFFFFFFF
	v = (v * 0x7FEB352D) & 0xFFFFFFFF
	v = (v ^ (v >> 15)) & 0xFFFFFFFF
	v = (v * 0x846CA68B) & 0xFFFFFFFF
	v = (v ^ (v >> 16)) & 0xFFFFFFFF
	return v


static func _ism_cell_hash(seed_v: int, x: int, y: int, salt: int) -> int:
	var v: int = ((seed_v & 0xFFFFFFFF) * 0x9E3779B9) & 0xFFFFFFFF
	v = (v ^ (((x & 0xFFFFFFFF) * 0x85EBCA6B) & 0xFFFFFFFF)) & 0xFFFFFFFF
	v = (v ^ (((y & 0xFFFFFFFF) * 0xC2B2AE35) & 0xFFFFFFFF)) & 0xFFFFFFFF
	v = (v ^ (salt & 0xFFFFFFFF)) & 0xFFFFFFFF
	return _ism_mix_hash(v)


static func _ism_hash_noise(seed_v: int, x: int, y: int) -> float:
	return float(_ism_cell_hash(seed_v, x, y, 0x68BC21EB) & 0xFFFF) / 32767.5 - 1.0


static func _ism_value_noise(seed_v: int, x: int, y: int, cell: int) -> float:
	var fc := float(cell)
	var gx := int(floor(float(x) / fc))
	var gy := int(floor(float(y) / fc))
	var lx := float(x - gx * cell) / fc
	var ly := float(y - gy * cell) / fc
	var sx := (lx * lx) * (3.0 - 2.0 * lx)
	var sy := (ly * ly) * (3.0 - 2.0 * ly)
	var south := lerpf(_ism_hash_noise(seed_v, gx, gy), _ism_hash_noise(seed_v, gx + 1, gy), sx)
	var north := lerpf(_ism_hash_noise(seed_v, gx, gy + 1), _ism_hash_noise(seed_v, gx + 1, gy + 1), sx)
	return lerpf(south, north, sy)


static func _ism_add_tree(x: int, y: int, ground: int, mats: Dictionary) -> void:
	for z in range(ground + 1, ground + 5):
		mats[(z << 16) | (y << 8) | x] = 8 # LOG
	for z in range(ground + 3, ground + 6):
		var radius := 1 if z == ground + 5 else 2
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if abs(dx) + abs(dy) > radius + 1:
					continue
				var key := (z << 16) | ((y + dy) << 8) | (x + dx)
				if not mats.has(key):
					mats[key] = 9 # LEAVES


static func _ism_generate_layout(seed_v: int, size: int) -> PackedInt32Array:
	var cache_key := (size << 20) ^ seed_v
	if _ism_layout_cache.has(cache_key):
		return _ism_layout_cache[cache_key]

	var n := size * size
	var den := float(maxi(1, size - 1))
	var center := size / 2
	var quarter := size / 4
	var far := size - quarter - 1
	var core_r := maxi(3, size / 30)
	var core_r2 := core_r * core_r
	var hr := maxi(5, size / 12)
	var hr2 := hr * hr
	var coast_lim := maxi(5, size / 14)

	var clim_t := PackedFloat32Array(); clim_t.resize(n)
	var clim_c := PackedFloat32Array(); clim_c.resize(n)
	var biomes := PackedInt32Array(); biomes.resize(n)
	var heights := PackedInt32Array(); heights.resize(n)

	for y in range(size):
		var ny := (float(y) / den) * 2.0 - 1.0
		var abs_ny := absf(ny)
		for x in range(size):
			var i := y * size + x
			var nx := (float(x) / den) * 2.0 - 1.0
			var edge := maxf(absf(nx), abs_ny)
			var t := clampf(nx * 0.90 + _ism_value_noise(seed_v ^ 0x29D1, x, y, 29) * 0.25, -1.0, 1.0)
			var h := clampf(-ny * 0.86 + _ism_value_noise(seed_v ^ 0x61C8, x, y, 31) * 0.24, -1.0, 1.0)
			var c := clampf((0.82 - edge) * 1.75 + _ism_value_noise(seed_v ^ 0x38AB, x, y, 37) * 0.22, -1.0, 1.0)
			var e := _ism_value_noise(seed_v ^ 0x713D, x, y, 19)
			var w := _ism_value_noise(seed_v ^ 0x4C91, x, y, 13)
			var d := _ism_value_noise(seed_v ^ 0x17A4B, x, y, 23)
			clim_t[i] = t
			clim_c[i] = c

			var bm := 0 # PLAINS
			if (x - center) * (x - center) + (y - far) * (y - far) <= core_r2:
				bm = 0
			elif (x - center) * (x - center) + (y - quarter) * (y - quarter) <= core_r2:
				bm = 1 # FOREST
			elif (x - far) * (x - far) + (y - far) * (y - far) <= core_r2:
				bm = 2 # DESERT
			elif (x - quarter) * (x - quarter) + (y - center) * (y - center) <= core_r2:
				bm = 3 # SNOW
			elif (x - quarter) * (x - quarter) + (y - quarter) * (y - quarter) < hr2 or (c > 0.45 and w > 0.35):
				bm = 5 # HIGHLANDS
			elif x <= coast_lim or c < -0.05:
				bm = 4 # COAST
			elif t < -0.28:
				bm = 3
			elif t > 0.28 and h < 0.18:
				bm = 2
			elif h > 0.22:
				bm = 1
			biomes[i] = bm

			var detail := _ism_value_noise(seed_v ^ 0x5F356, x, y, 7)
			var peaks := (3.0 + absf(w) * 4.0) if bm == 5 else 0.0
			var base := 4.0 + c * 1.8 - e * 1.3 + d * 1.0 + detail * 1.4 + peaks
			if bm == 4:
				heights[i] = clampi(int(floor(base - 1.0 + 0.5)), 0, 3)
			else:
				heights[i] = clampi(int(floor(base + 0.5)), 1, 11)

	var mats: Dictionary = {}
	for y in range(size):
		for x in range(size):
			var i := y * size + x
			var bm := biomes[i]
			var ht := heights[i]
			var vhash := _ism_cell_hash(seed_v, x, y, 0xA511E9B3)
			var mat := 4 # GRASS
			if bm == 2:
				mat = 11 if (vhash % 19 == 0) else 6
			elif bm == 3:
				mat = 11 if (ht > 9 and vhash % 7 == 0) else 7
			elif bm == 4:
				mat = 10 if (ht <= 1 and clim_c[i] < -0.25) else 6
			elif bm == 5:
				mat = 7 if (clim_t[i] < -0.48 and ht >= 10 and vhash % 3 == 0) else 11
			else:
				mat = 5 if (vhash % 29 == 0) else 4

			var h0 := heights[i - 1] if x > 0 else ht
			var h1 := heights[i + 1] if x + 1 < size else ht
			var h2 := heights[i - size] if y > 0 else ht
			var h3 := heights[i + size] if y + 1 < size else ht
			var exp_x := (bm != 2 and bm != 4) and maxi(abs(ht - h0), abs(ht - h1)) >= 3
			var exp_y := maxi(abs(ht - h2), abs(ht - h3)) >= 3
			if exp_x or exp_y:
				mat = 11
			mats[(ht << 16) | (y << 8) | x] = mat

	var sites: Array[Vector2i] = []
	var forest_y := size / 4
	var fi := forest_y * size + center
	if size >= 17 and biomes[fi] == 1:
		sites.append(Vector2i(center, forest_y))
		_ism_add_tree(center, forest_y, heights[fi], mats)

	# UE 5.6 FRandomStream LCG
	var rs_s: int = (seed_v ^ 0x51F15E) & 0xFFFFFFFF
	var spb := StreamPeerBuffer.new()
	spb.resize(4)
	var attempts := clampi(n / 80, 24, 420)
	var lo := 4
	var hi := size - 5
	var rng_span := float((hi - lo) + 1)
	for _a in range(attempts):
		rs_s = (rs_s * 196314165 + 907633515) & 0xFFFFFFFF
		spb.seek(0); spb.put_u32(0x3F800000 | ((rs_s >> 9) & 0x7FFFFF)); spb.seek(0)
		var fx := spb.get_float() - 1.0
		var tx := lo + int(fx * rng_span)
		rs_s = (rs_s * 196314165 + 907633515) & 0xFFFFFFFF
		spb.seek(0); spb.put_u32(0x3F800000 | ((rs_s >> 9) & 0x7FFFFF)); spb.seek(0)
		var fy := spb.get_float() - 1.0
		var ty := lo + int(fy * rng_span)
		var idx := ty * size + tx
		if biomes[idx] != 1 or (_ism_cell_hash(seed_v, tx, ty, 0x3C6EF372) % 5) != 0:
			continue
		var close := false
		for s in sites:
			if abs(tx - s.x) < 6 and abs(ty - s.y) < 6:
				close = true
				break
		if close:
			continue
		sites.append(Vector2i(tx, ty))
		_ism_add_tree(tx, ty, heights[idx], mats)

	var keys: Array = mats.keys()
	keys.sort()
	var packed := PackedInt32Array()
	packed.resize(keys.size())
	for k_i in range(keys.size()):
		var key: int = keys[k_i]
		packed[k_i] = (int(mats[key]) << 24) | key
	_ism_layout_cache[cache_key] = packed
	return packed


static func _ism_block_color(t: int) -> Color:
	match t:
		4: return Color(0.32, 0.72, 0.28) # GRASS
		5: return Color(0.52, 0.36, 0.22) # DIRT
		6: return Color(0.86, 0.78, 0.52) # SAND
		7: return Color(0.92, 0.95, 0.98) # SNOW
		8: return Color(0.44, 0.28, 0.16) # LOG
		9: return Color(0.18, 0.54, 0.22) # LEAVES
		10: return Color(0.20, 0.52, 0.86) # WATER
		_: return Color(0.56, 0.58, 0.62) # STONE


static func _build_ism_profile_voxel(b, size: int, do_blast: bool) -> void:
	b.set_gravity(10.0)
	var half_plate := (float(size) + 180.0) * 0.5
	var plate_s = b._make_box_shape(Vector3(half_plate, 0.5, half_plate))
	b._add_body(plate_s, Transform3D(Basis.IDENTITY, Vector3(0.0, -2.5, 0.0)), false, 0.0, b.SHAPE_BOX, Vector3(half_plate * 2.0, 1.0, half_plate * 2.0), Color(0.30, 0.30, 0.32), 0.7, 0.0)

	var box_s = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	var packed := _ism_generate_layout(1337, size)
	var c := float(size - 1) * 0.5
	var dyn_rids := PackedInt64Array()
	dyn_rids.resize(packed.size())
	var dyn_list: Array = []
	dyn_list.resize(packed.size())

	for i in range(packed.size()):
		var v := packed[i]
		var bx := v & 0xFF
		var by := (v >> 8) & 0xFF
		var bz := (v >> 16) & 0xFF
		var bt := (v >> 24) & 0xFF
		var pos := Vector3(float(by) - c, float(bz) + 5.0, -(float(bx) - c))
		var bidx: int = b._add_body(box_s, Transform3D(Basis.IDENTITY, pos), true, 1.0, b.SHAPE_BOX, Vector3.ONE, _ism_block_color(bt), 0.7, 0.0)
		var rid: RID = b.body_rids[bidx]
		dyn_list[i] = rid
		dyn_rids[i] = rid.get_id()

	b.demo_state["ism_size"] = size
	b.demo_state["ism_blast"] = do_blast
	b.demo_state["ism_exploded"] = false
	b.demo_state["ism_dyn_list"] = dyn_list
	b.demo_state["ism_dyn_rids"] = dyn_rids


static func _step_ism_profile_blast(b, tick: int) -> void:
	if not bool(b.demo_state.get("ism_blast", false)) or bool(b.demo_state.get("ism_exploded", false)):
		return
	var blast_tick := maxi(1, int(round(1.5 * float(Engine.physics_ticks_per_second))))
	if tick < blast_tick:
		return
	b.demo_state["ism_exploded"] = true
	var sz := float(b.demo_state.get("ism_size", 64))
	var center := Vector3(0.0, -1.5 - sz * 0.10, 0.0)
	var radius := sz * 0.35
	var vel_change := 25.0
	if ClassDB.class_exists(&"PlayForgePhysicsBatch") and ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"apply_radial_velocity_batch"):
		var rid_ids: PackedInt64Array = b.demo_state.get("ism_dyn_rids", PackedInt64Array())
		ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"apply_radial_velocity_batch", rid_ids, center, radius, vel_change, false)
	else:
		var ps := PhysicsServer3D
		var r_sq := radius * radius
		var dyn_list: Array = b.demo_state.get("ism_dyn_list", [])
		for rid in dyn_list:
			var xf: Transform3D = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var off := xf.origin - center
			var d_sq := off.length_squared()
			if d_sq >= r_sq:
				continue
			var dist := sqrt(d_sq)
			var dir := (off / dist) if dist > 0.0001 else Vector3.UP
			var dv := dir * vel_change * (1.0 - dist / radius)
			var lv: Vector3 = ps.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_SLEEPING, false)
			ps.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, lv + dv)
