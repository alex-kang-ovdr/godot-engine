extends RefCounted
## Performance (#20..#64), Particle (#65), and Compounds (#66..#68) demos ported from PhysicsTests.

const PYRAMID_CFGS := {
	20: [1, 10], 21: [2, 10], 22: [3, 10], 23: [5, 10], 24: [10, 10],
	25: [1, 20], 26: [2, 20], 27: [3, 20], 28: [5, 20], 29: [10, 20],
	30: [1, 30], 31: [2, 30], 32: [3, 30], 33: [5, 30], 34: [10, 30],
	35: [5,  5], 36: [10, 5], 37: [20, 5], 38: [30, 5], 39: [50,  5],
}

const JOINT_CHAIN_CFGS := {
	53: [10, 5, true],  54: [20, 5, true],  55: [20, 10, true],
	56: [10, 5, false], 57: [20, 5, false], 58: [20, 10, false],
}


static func build(b, demo_id: int, root: Node3D) -> void:
	if PYRAMID_CFGS.has(demo_id):
		var cfg: Array = PYRAMID_CFGS[demo_id]
		_build_pyramids(b, cfg[0], cfg[1])
	elif JOINT_CHAIN_CFGS.has(demo_id):
		var cfg: Array = JOINT_CHAIN_CFGS[demo_id]
		_build_joint_chains(b, cfg[0], cfg[1], cfg[2])
	else:
		match demo_id:
			40: _build_40_41_3200_boxes(b, false)
			41: _build_40_41_3200_boxes(b, true)
			42: _build_42_43_toothpicks(b, false)
			43: _build_42_43_toothpicks(b, true)
			44: _build_44_mixed_convex_basket(b)
			45: _build_45_capsules_basket(b)
			46: _build_46_convex_cylinders_basket(b)
			47: _build_47_random_convex_basket(b)
			48: _build_48_convex_randomly_on_mesh(b, root)
			49: _build_49_50_heavy_boxes_on_convex(b, root, false)
			50: _build_49_50_heavy_boxes_on_convex(b, root, true)
			51: _build_51_52_convex_on_mesh(b, root, true)
			52: _build_51_52_convex_on_mesh(b, root, false)
			59: _build_59_compound_asteroids(b)
			60: _build_60_61_bumpy_plane(b, root, false)
			61: _build_60_61_bumpy_plane(b, root, true)
			62: _build_62_aabb_test(b, root)
			63: _build_63_64_triangle_soup(b, root, false)
			64: _build_63_64_triangle_soup(b, root, true)
			65: _build_65_particles(b, root)
			66: _build_66_simple_compound(b)
			67: _build_67_1024_simple_compounds(b)
			68: _build_68_128_complicated_compounds(b)


static func step(b, demo_id: int, tick: int, root: Node3D) -> void:
	if demo_id == 65:
		_step_65_particles(b, tick, root)


static func _build_pyramids(b, count: int, height: int) -> void:
	b._add_ground(250.0, 0.0, 0.7, 0.0)
	var bs = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	var dx := 1.125
	var z_start := -2.5 * float(count - 1)
	for p in range(count):
		var pz := z_start + float(p) * 5.0
		var hue := fmod(0.52 + float(p) * 0.07, 1.0)
		for row in range(height):
			var cols := height - row
			var y := 0.5 + float(row) * 1.0
			var x_start := -0.5 * float(cols - 1) * dx
			var col := Color.from_hsv(hue, 0.68, 0.78 + 0.20 * (float(row) / float(height)))
			for c in range(cols):
				b._add_body(bs, Transform3D(Basis.IDENTITY, Vector3(x_start + float(c) * dx, y, pz)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, col, 0.6, 0.0)


static func _build_40_41_3200_boxes(b, with_basket: bool) -> void:
	b._add_ground(60.0)
	if with_basket:
		b._add_basket_walls(10.0, 10.0, 1.0)
	var bs = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	for layer in range(50):
		var col := Color.from_hsv(fmod(float(layer) * 0.04, 1.0), 0.72, 0.90)
		var y := 5.0 + float(layer) * 3.0
		for ix in range(8):
			for iz in range(8):
				var x := -8.0 + float(ix) * 2.0
				var z := -8.0 + float(iz) * 2.0
				b._add_body(bs, Transform3D(Basis.IDENTITY, Vector3(x, y, z)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, col, 0.5, 0.05)


static func _build_42_43_toothpicks(b, use_ccd: bool) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(10.0, 10.0, 1.0)
	var cs = b._make_cone_convex_shape(0.10, 5.0, 8)
	for layer in range(16):
		var col := Color.from_hsv(0.08 + float(layer) * 0.03, 0.75, 0.92)
		for ix in range(8):
			for iz in range(8):
				var pos := Vector3(-8.0 + float(ix) * 2.0, 15.0 + float(layer) * 15.0, -8.0 + float(iz) * 2.0)
				var rot = Basis.from_euler(Vector3(b.rng.randf_range(0, TAU), b.rng.randf_range(0, TAU), b.rng.randf_range(0, TAU)))
				b._add_body(cs, Transform3D(rot, pos), true, 1.0, b.SHAPE_CONE, Vector3(0.20, 5.0, 0.20), col, 0.5, 0.05, 0.0, 0.0, 1, 1, use_ccd)


static func _build_44_mixed_convex_basket(b) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(10.0, 10.0, 0.9)
	var s_box = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	var s_cone = b._make_cone_convex_shape(0.5, 2.0, 12)
	var s_cyl = b._make_cylinder_convex_shape(0.5, 2.0, 12)
	var s_cap = b._make_capsule_shape(0.5, 2.0)
	var s_sph = b._make_sphere_shape(0.5)
	for layer in range(4):
		var base_y := 8.0 + float(layer) * 18.0
		for ix in range(8):
			for iz in range(8):
				var x := -7.0 + float(ix) * 2.0
				var z := -7.0 + float(iz) * 2.0
				b._add_body(s_box,  Transform3D(Basis.IDENTITY, Vector3(x, base_y + 0.0, z)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, Color(0.22, 0.78, 0.96))
				b._add_body(s_cone, Transform3D(Basis.IDENTITY, Vector3(x, base_y + 3.2, z)), true, 1.0, b.SHAPE_CONE, Vector3(1.0, 2.0, 1.0), Color(0.92, 0.36, 0.64))
				b._add_body(s_cyl,  Transform3D(Basis.IDENTITY, Vector3(x, base_y + 6.4, z)), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 2.0, 1.0), Color(0.96, 0.62, 0.20))
				b._add_body(s_cap,  Transform3D(Basis.IDENTITY, Vector3(x, base_y + 9.6, z)), true, 1.0, b.SHAPE_CAPSULE, Vector3(1.0, 1.0, 1.0), Color(0.28, 0.88, 0.52))
				b._add_body(s_sph,  Transform3D(Basis.IDENTITY, Vector3(x, base_y + 12.8, z)), true, 1.0, b.SHAPE_SPHERE, Vector3.ONE, Color(0.96, 0.84, 0.24))


static func _build_45_capsules_basket(b) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(10.0, 10.0, 0.9)
	var cap_s = b._make_capsule_shape(0.45, 1.8)
	for layer in range(16):
		var col := Color.from_hsv(0.32 + float(layer) * 0.025, 0.72, 0.92)
		for ix in range(8):
			for iz in range(8):
				var pos := Vector3(-7.0 + float(ix) * 2.0, 4.0 + float(layer) * 2.4, -7.0 + float(iz) * 2.0)
				var rot = Basis(Vector3.RIGHT, b.rng.randf_range(0.0, 0.2 * PI))
				b._add_body(cap_s, Transform3D(rot, pos), true, 1.0, b.SHAPE_CAPSULE, Vector3(0.9, 0.9, 0.9), col, 0.45, 0.05)


static func _build_46_convex_cylinders_basket(b) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(10.0, 10.0, 1.0)
	var cyl_s = b._make_cylinder_convex_shape(0.5, 2.0, 16)
	for layer in range(16):
		var col := Color.from_hsv(0.76 + float(layer) * 0.02, 0.68, 0.92)
		for ix in range(8):
			for iz in range(8):
				var pos := Vector3(-8.0 + float(ix) * 2.0, 25.0 + float(layer) * 10.0, -8.0 + float(iz) * 2.0)
				var rot = Basis(Vector3.RIGHT, b.rng.randf_range(0.0, 0.2 * PI))
				b._add_body(cyl_s, Transform3D(rot, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 2.0, 1.0), col, 0.5, 0.05)


static func _build_47_random_convex_basket(b) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(10.0, 10.0, 0.9)
	# Cache 16 distinct random convex hulls for fast load + diverse narrow-phase
	var hulls: Array[RID] = []
	for h_i in range(16):
		hulls.append(b._make_random_hull_shape(b.rng, 0.65))
	for layer in range(16):
		var col := Color.from_hsv(0.02 + float(layer) * 0.05, 0.76, 0.94)
		for ix in range(8):
			for iz in range(8):
				var pos := Vector3(-7.0 + float(ix) * 2.0, 4.0 + float(layer) * 2.2, -7.0 + float(iz) * 2.0)
				var rot = Basis.from_euler(Vector3(b.rng.randf_range(0, TAU), b.rng.randf_range(0, TAU), 0))
				b._add_body(hulls[(layer * 7 + ix + iz) % 16], Transform3D(rot, pos), true, 1.0, b.SHAPE_CONVEX, Vector3(1.30, 1.30, 1.30), col, 0.5, 0.05)


static func _build_48_convex_randomly_on_mesh(b, root: Node3D) -> void:
	var faces: PackedVector3Array = b._build_plane_faces(100.0, 100.0, 60, 60, 0.05)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.6, 0.05)
	b._add_visual_mesh(root, faces, Color(0.18, 0.24, 0.34))

	var cyl = b._make_cylinder_convex_shape(0.5, 0.5, 8)
	var rot := Basis(Vector3.RIGHT, deg_to_rad(10.0))
	for ix in range(40):
		for iz in range(40):
			var pos = Vector3(-40.0 + float(ix) * 2.05, b.rng.randf_range(15.0, 25.0), -40.0 + float(iz) * 2.05)
			var col := Color.from_hsv(0.50 + 0.005 * float(ix), 0.72, 0.90)
			var idx: int = b._add_body(cyl, Transform3D(rot, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 0.5, 1.0), col, 0.5, 0.05)
			PhysicsServer3D.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, -5, 0))


static func _build_49_50_heavy_boxes_on_convex(b, root: Node3D, use_ccd: bool) -> void:
	var faces: PackedVector3Array = b._build_plane_faces(100.0, 100.0, 60, 60, 0.05)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 1.0, 0.0)
	b._add_visual_mesh(root, faces, Color(0.18, 0.24, 0.34))

	var cyl = b._make_cylinder_convex_shape(0.5, 0.5, 8)
	var rot := Basis(Vector3.RIGHT, deg_to_rad(10.0))
	for ix in range(40):
		for iz in range(40):
			var pos = Vector3(-40.0 + float(ix) * 2.0, 20.0 + b.rng.randf(), -40.0 + float(iz) * 2.0)
			var idx: int = b._add_body(cyl, Transform3D(rot, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 0.5, 1.0), Color(0.24, 0.80, 0.94), 1.0, 0.0, 0.0, 0.0, 1, 1, use_ccd)
			PhysicsServer3D.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, -5, 0))

	var hbox = b._make_box_shape(Vector3(4.0, 4.0, 4.0))
	for ix in range(10):
		for iz in range(10):
			var pos := Vector3(-40.0 + float(ix) * 8.0, 40.0, -40.0 + float(iz) * 8.0)
			var idx: int = b._add_body(hbox, Transform3D(Basis.IDENTITY, pos), true, 500.0, b.SHAPE_BOX, Vector3(8.0, 8.0, 8.0), Color(0.95, 0.36, 0.24), 1.0, 0.0)
			PhysicsServer3D.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, -5, 0))


static func _build_51_52_convex_on_mesh(b, root: Node3D, irregular: bool) -> void:
	var odd_dp := Vector3(0, 0, 15.0) if irregular else Vector3.ZERO
	var faces: PackedVector3Array = b._build_plane_faces(120.0, 120.0, 60, 60, 0.0, odd_dp)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.6, 0.05)
	b._add_visual_mesh(root, faces, Color(0.22, 0.26, 0.36) if irregular else Color(0.18, 0.26, 0.34))

	var cyl = b._make_cylinder_convex_shape(0.5, 0.5, 4 if irregular else 8)
	for ix in range(40):
		for iz in range(40):
			var pos = Vector3(-40.0 + float(ix) * 2.05, 0.55 + b.rng.randf(), -40.0 + float(iz) * 2.05)
			var col := Color.from_hsv(0.12 + 0.008 * float(iz), 0.72, 0.92)
			b._add_body(cyl, Transform3D(Basis.IDENTITY, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 0.5, 1.0), col, 0.5, 0.05)


static func _build_joint_chains(b, grid_n: int, chain_len: int, is_revolute: bool) -> void:
	var gidx: int = b._add_ground(250.0)
	var g_rid: RID = b.body_rids[gidx]
	var spacing_x := (float(chain_len) + 2.0) if is_revolute else ((float(chain_len) + 2.0) * 2.0)
	var spacing_z := 2.0 if is_revolute else ((float(chain_len) + 2.0) * 2.0)
	var half_span_x := float(grid_n - 1) * 0.5 * spacing_x
	var half_span_z := float(grid_n - 1) * 0.5 * spacing_z

	if is_revolute:
		var ls = b._make_box_shape(Vector3(0.4, 0.05, 0.2))
		for ix in range(grid_n):
			for iz in range(grid_n):
				var bx := float(ix) * spacing_x - half_span_x
				var bz := float(iz) * spacing_z - half_span_z
				var by := float(chain_len) * 2.0 + 5.0
				var prev: RID = g_rid
				var col := Color.from_hsv(fmod(float(ix + iz) * 0.04, 1.0), 0.72, 0.92)
				for k in range(chain_len):
					var lidx: int = b._add_body(ls, Transform3D(Basis.IDENTITY, Vector3(bx + 0.5 + float(k), by, bz)), true, 1.0, b.SHAPE_BOX, Vector3(0.8, 0.10, 0.4), col, 0.4, 0.05)
					b._add_hinge_joint(prev, b.body_rids[lidx], Vector3(bx + float(k), by, bz), Vector3.BACK, 0.16, true)
					prev = b.body_rids[lidx]
	else:
		# Exact 1:1 parity with PhysicsTests pbSphericalJointChains.h (spacing=(L+2)*2, step=2.0, r=0.5)
		var ss = b._make_sphere_shape(0.5)
		for ix in range(grid_n):
			for iz in range(grid_n):
				var bx := float(ix) * spacing_x - half_span_x
				var bz := float(iz) * spacing_z - half_span_z
				var by := float(chain_len) * 2.0 + 5.0
				var prev: RID
				var col := Color.from_hsv(fmod(0.50 + float(ix + iz) * 0.03, 1.0), 0.75, 0.94)
				for k in range(chain_len):
					var is_root := (k == 0)
					var lidx: int = b._add_body(ss, Transform3D(Basis.IDENTITY, Vector3(bx - float(k) * 2.0, by, bz)), not is_root, 1.0, b.SHAPE_SPHERE, Vector3.ONE, Color(0.5, 0.55, 0.65) if is_root else col, 1.0, 0.0)
					if k > 0:
						b._add_pin_joint(prev, b.body_rids[lidx], Vector3(bx - float(k - 1) * 2.0, by, bz), true)
					if k == chain_len - 1:
						PhysicsServer3D.body_set_state(b.body_rids[lidx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, 0, 10.0))
					prev = b.body_rids[lidx]


static func _build_59_compound_asteroids(b) -> void:
	# Exact 1:1 parity with PhysicsTests pbCompoundAsteroid.h (planet + 20 x 64-box asteroids, zero gravity)
	b.set_gravity(0.0)
	b._add_body(b._make_sphere_shape(3.0), Transform3D.IDENTITY, true, 124.0, b.SHAPE_SPHERE, Vector3(6.0, 6.0, 6.0), Color(0.22, 0.55, 0.95), 1.0, 0.0)
	var sub_shapes: Array[RID] = []
	for i in range(8):
		var ext := 0.05 + float(i) * 0.04
		sub_shapes.append(b._make_box_shape(Vector3(ext, ext, ext)))
	for a in range(20):
		var ang := TAU * float(a) / 20.0
		var orbit_pos := Vector3(sin(ang) * 10.0, 0.0, cos(ang) * 10.0)
		var lin_vel := Vector3.UP.cross(orbit_pos)
		var start_pos := orbit_pos - lin_vel * 5.0
		var subs: Array[Dictionary] = []
		var col := Color.from_hsv(0.06 + float(a) * 0.02, 0.55, 0.85)
		for s in range(64):
			var lpos = Vector3(b.rng.randf_range(-1.0, 1.0), b.rng.randf_range(-1.0, 1.0), b.rng.randf_range(-1.0, 1.0))
			var lrot = Basis.from_euler(Vector3(b.rng.randf_range(0, TAU), b.rng.randf_range(0, TAU), b.rng.randf_range(0, TAU)))
			var ext := 0.05 + float(s % 8) * 0.04
			subs.append({"shape": sub_shapes[s % 8], "local_xf": Transform3D(lrot, lpos), "group": b.SHAPE_BOX, "scale": Vector3(ext * 2.0, ext * 2.0, ext * 2.0), "color": col})
		var aidx: int = b._add_compound_body(subs, Transform3D(Basis.IDENTITY, start_pos), true, 20.0, 1.0, 0.0)
		PhysicsServer3D.body_set_state(b.body_rids[aidx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, lin_vel)
		PhysicsServer3D.body_set_state(b.body_rids[aidx], PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3(b.rng.randf(), b.rng.randf(), b.rng.randf()))


static func _build_60_61_bumpy_plane(b, root: Node3D, is_debris: bool) -> void:
	# Exact 1:1 parity with PhysicsTests pbDebrisOnUnevenMesh.h (120x120 heightfield, sin(x)*cos(z), friction=0)
	b._add_ground(75.0, -2.0, 1.0, 0.0)
	var faces: PackedVector3Array = b._build_heightfield_faces(120.0, 120.0, 120, 120, 0.30, 1.0)
	var rot := Basis(Vector3.BACK, -PI / 8.0)
	var xf := Transform3D(rot, Vector3(0, 20.0, 0))
	var ms = b._make_concave_mesh_shape(faces, false)
	b._add_body(ms, xf, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.0, 0.0)
	b._add_visual_mesh(root, faces, Color(0.26, 0.34, 0.48) if not is_debris else Color(0.32, 0.28, 0.42), xf)

	var cyl = b._make_cylinder_convex_shape(0.5, 0.5, 8)
	for ix in range(40):
		for iz in range(40):
			var pos = Vector3(-40.0 + float(ix) * 2.0, 40.0 + b.rng.randf_range(0.0, 10.0), -40.0 + float(iz) * 2.0)
			var col := Color.from_hsv(0.56 if not is_debris else 0.08, 0.72, 0.92)
			b._add_body(cyl, Transform3D(Basis.IDENTITY, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 0.5, 1.0), col, 0.0, 0.0)


static func _build_62_aabb_test(b, root: Node3D) -> void:
	b._add_ground(200.0)
	# 10 large concentric outer triangle-mesh rings whose AABBs overlap the interior
	for r_i in range(10):
		var rad := 65.0 + float(r_i) * 9.0
		var rfaces := PackedVector3Array()
		for t in range(180):
			var a0 := TAU * float(t) / 180.0
			var a1 := TAU * float(t + 1) / 180.0
			var p0 := Vector3(cos(a0) * rad, 0.5, sin(a0) * rad)
			var p1 := Vector3(cos(a1) * rad, 0.5, sin(a1) * rad)
			var p2 := Vector3(cos(a0) * (rad + 2.5), 4.5, sin(a0) * (rad + 2.5))
			rfaces.append(p0); rfaces.append(p1); rfaces.append(p2)
		var ms = b._make_concave_mesh_shape(rfaces)
		b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.5, 0.05)
		b._add_visual_mesh(root, rfaces, Color.from_hsv(0.58 + 0.03 * float(r_i), 0.55, 0.70))

	var cyl = b._make_cylinder_convex_shape(0.5, 0.5, 8)
	for ix in range(40):
		for iz in range(40):
			var pos = Vector3(-40.0 + float(ix) * 2.05, 8.0 + b.rng.randf_range(0.0, 8.0), -40.0 + float(iz) * 2.05)
			b._add_body(cyl, Transform3D(Basis.IDENTITY, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 0.5, 1.0), Color(0.24, 0.85, 0.65), 0.5, 0.05)


static func _build_63_64_triangle_soup(b, root: Node3D, use_ccd: bool) -> void:
	b._add_ground(75.0, -55.0)
	b._add_basket_walls(55.0, 55.0, 0.5)
	var soup := PackedVector3Array()
	for i in range(1500):
		var c = Vector3(b.rng.randf_range(-48, 48), b.rng.randf_range(-42, 42), b.rng.randf_range(-48, 48))
		var p0 = c + Vector3(b.rng.randf_range(-2.2, 2.2), b.rng.randf_range(-0.6, 0.6), b.rng.randf_range(-2.2, 2.2))
		var p1 = c + Vector3(b.rng.randf_range(-2.2, 2.2), b.rng.randf_range(-0.6, 0.6), b.rng.randf_range(-2.2, 2.2))
		var p2 = c + Vector3(b.rng.randf_range(-2.2, 2.2), b.rng.randf_range(-0.6, 0.6), b.rng.randf_range(-2.2, 2.2))
		if (p1 - p0).cross(p2 - p0).y > 0.0:
			var tmp: Vector3 = p1; p1 = p2; p2 = tmp
		soup.append(p0); soup.append(p1); soup.append(p2)
	var ms = b._make_concave_mesh_shape(soup, true)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.5, 0.0)
	b._add_visual_mesh(root, soup, Color(0.32, 0.42, 0.58))

	var cyl = b._make_cylinder_convex_shape(0.5, 0.5, 8)
	for ix in range(40):
		for iz in range(40):
			var pos = Vector3(-40.0 + float(ix) * 2.05, 55.0 + b.rng.randf_range(0.0, 10.0), -40.0 + float(iz) * 2.05)
			b._add_body(cyl, Transform3D(Basis.IDENTITY, pos), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 0.5, 1.0), Color(0.96, 0.64, 0.22), 0.5, 0.0, 0.0, 0.0, 1, 1, use_ccd)


static func _build_65_particles(b, root: Node3D) -> void:
	b._add_ground(20.0, 0.0, 0.2, 0.7)
	var p_s = b._make_box_shape(Vector3(2.2, 0.1, 2.2))
	for i in range(5):
		b._add_body(p_s, Transform3D(Basis(Vector3.BACK, deg_to_rad(42.0)), Vector3(1.1, 18.0 - float(i) * 3.6, 0)), false, 0.0, b.SHAPE_BOX, Vector3(4.4, 0.2, 4.4), Color(0.28, 0.42, 0.62), 0.2, 0.7)
	for i in range(4):
		b._add_body(p_s, Transform3D(Basis(Vector3.BACK, deg_to_rad(-42.0)), Vector3(-1.1, 16.2 - float(i) * 3.6, 0)), false, 0.0, b.SHAPE_BOX, Vector3(4.4, 0.2, 4.4), Color(0.34, 0.48, 0.68), 0.2, 0.7)

	# Pre-allocate raycast-advected particle pool (rendered with MultiMesh spheres)
	var max_p := 600
	var p_pos := PackedVector3Array()
	var p_vel := PackedVector3Array()
	var p_alive := PackedByteArray()
	p_pos.resize(max_p)
	p_vel.resize(max_p)
	p_alive.resize(max_p)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = max_p
	var sm := SphereMesh.new()
	sm.radius = 0.14
	sm.height = 0.28
	sm.radial_segments = 6
	sm.rings = 4
	mm.mesh = sm
	for i in range(max_p):
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0, -100, 0)))
		mm.set_instance_color(i, Color.from_hsv(0.52 + 0.15 * float(i % 10) / 10.0, 0.82, 0.98))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.4
	mmi.material_override = mat
	if DisplayServer.get_name() != "headless":
		root.add_child(mmi)
		b.extra_nodes.append(mmi)
	b.demo_state["p_pos"] = p_pos
	b.demo_state["p_vel"] = p_vel
	b.demo_state["p_alive"] = p_alive
	b.demo_state["p_cursor"] = 0
	b.demo_state["p_mm"] = mm


static func _step_65_particles(b, _tick: int, _root: Node3D) -> void:
	var st: Dictionary = b.demo_state
	if not st.has("p_pos"):
		return
	var p_pos: PackedVector3Array = st.p_pos
	var p_vel: PackedVector3Array = st.p_vel
	var p_alive: PackedByteArray = st.p_alive
	var cur: int = st.p_cursor
	var max_p := p_pos.size()
	# Emit 6 particles per tick
	for _e in range(6):
		p_pos[cur] = Vector3(1.0 + b.rng.randf_range(-0.35, 0.35), 20.5, b.rng.randf_range(-0.35, 0.35))
		p_vel[cur] = Vector3(b.rng.randf_range(-1.2, 1.2), -1.5, b.rng.randf_range(-1.2, 1.2))
		p_alive[cur] = 1
		cur = (cur + 1) % max_p
	st.p_cursor = cur

	var dt := 1.0 / 60.0
	var dss = PhysicsServer3D.space_get_direct_state(b.space_rid)
	var q := PhysicsRayQueryParameters3D.new()
	var mm: MultiMesh = st.p_mm
	var headless := (DisplayServer.get_name() == "headless")
	var hits := 0
	for i in range(max_p):
		if p_alive[i] == 0:
			continue
		var v := p_vel[i] + Vector3(0, -10.0 * dt, 0)
		var p0 := p_pos[i]
		var p1 := p0 + v * dt
		if dss != null:
			q.from = p0
			q.to = p1
			var t_rq0 := Time.get_ticks_usec()
			var res := dss.intersect_ray(q)
			b.last_query_ms += float(Time.get_ticks_usec() - t_rq0) * 0.001
			if not res.is_empty():
				hits += 1
				var n: Vector3 = res.normal
				var hp: Vector3 = res.position
				var vn := v.dot(n)
				if vn < 0.0:
					v = (v - n * vn) * 0.82 - n * (vn * 0.55)
				p1 = hp + n * 0.08
		if p1.y < 0.14:
			p1.y = 0.14
			v.y = absf(v.y) * 0.5
			v.x *= 0.85; v.z *= 0.85
		p_pos[i] = p1
		p_vel[i] = v
		if not headless:
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p1))
	st.p_pos = p_pos
	st.p_vel = p_vel
	st.p_alive = p_alive
	b.last_ray_hits = hits


static func _build_66_simple_compound(b) -> void:
	b._add_ground(20.0)
	var s1 = b._make_box_shape(Vector3(1.0, 0.5, 0.5))
	var s2 = b._make_box_shape(Vector3(0.5, 1.0, 0.5))
	var rot := Basis(Vector3.BACK, deg_to_rad(45.0))
	var subs: Array[Dictionary] = [
		{"shape": s1, "local_xf": Transform3D(rot, Vector3.ZERO), "group": b.SHAPE_BOX, "scale": Vector3(2.0, 1.0, 1.0), "color": Color(0.22, 0.80, 0.96)},
		{"shape": s2, "local_xf": Transform3D(rot, Vector3.ZERO), "group": b.SHAPE_BOX, "scale": Vector3(1.0, 2.0, 1.0), "color": Color(0.96, 0.58, 0.22)},
	]
	b._add_compound_body(subs, Transform3D(Basis.IDENTITY, Vector3(0, 8, 0)), true, 1.0, 0.5, 0.05)


static func _build_67_1024_simple_compounds(b) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(10.0, 10.0, 0.9)
	var s1 = b._make_box_shape(Vector3(0.5, 0.25, 0.25))
	var s2 = b._make_box_shape(Vector3(0.25, 0.5, 0.25))
	for layer in range(16):
		var c1 := Color.from_hsv(0.52 + float(layer) * 0.02, 0.72, 0.92)
		var c2 := Color.from_hsv(0.06 + float(layer) * 0.02, 0.78, 0.94)
		for ix in range(8):
			for iz in range(8):
				var pos := Vector3(-7.0 + float(ix) * 2.0, 4.0 + float(layer) * 2.0, -7.0 + float(iz) * 2.0)
				var subs: Array[Dictionary] = [
					{"shape": s1, "local_xf": Transform3D.IDENTITY, "group": b.SHAPE_BOX, "scale": Vector3(1.0, 0.5, 0.5), "color": c1},
					{"shape": s2, "local_xf": Transform3D.IDENTITY, "group": b.SHAPE_BOX, "scale": Vector3(0.5, 1.0, 0.5), "color": c2},
				]
				b._add_compound_body(subs, Transform3D(Basis.IDENTITY, pos), true, 1.0, 0.5, 0.05)


static func _build_68_128_complicated_compounds(b) -> void:
	b._add_ground(100.0)
	b._add_basket_walls(12.0, 12.0, 0.9)
	var bar_s = b._make_box_shape(Vector3(1.0, 0.22, 0.22))
	for layer in range(8):
		for ix in range(4):
			for iz in range(4):
				var pos := Vector3(-6.0 + float(ix) * 4.0, 8.0 + float(layer) * 6.5, -6.0 + float(iz) * 4.0)
				var subs: Array[Dictionary] = []
				var hue := fmod(float(layer * 4 + ix) * 0.06, 1.0)
				for k in range(10):
					var ly := -2.25 + float(k) * 0.5
					var lrot := Basis(Vector3.UP, float(k) * 0.35)
					subs.append({"shape": bar_s, "local_xf": Transform3D(lrot, Vector3(0, ly, 0)), "group": b.SHAPE_BOX, "scale": Vector3(2.0, 0.44, 0.44), "color": Color.from_hsv(hue, 0.72, 0.75 + 0.02 * float(k))})
				b._add_compound_body(subs, Transform3D(Basis.IDENTITY, pos), true, 5.0, 0.5, 0.05)
