extends RefCounted
## Basic (#0..#14) and Joints (#15..#19) demos ported from PhysicsTests.

static func build(b, demo_id: int, root: Node3D) -> void:
	match demo_id:
		0: _build_00_falling_box(b)
		1: _build_01_falling_convex_on_mesh(b, root)
		2: _build_02_varying_restitution(b)
		3: _build_03_05_varying_friction(b, Vector3(0.5, 0.5, 0.5), 8.0)
		4: _build_03_05_varying_friction(b, Vector3(0.5, 0.05, 0.5), 8.0)
		5: _build_03_05_varying_friction(b, Vector3(0.2, 0.8, 0.2), 10.0)
		6: _build_06_friction_test(b)
		7: _build_07_tilted_box(b)
		8: _build_08_varying_slopes(b)
		9: _build_09_sliding_on_box(b)
		10: _build_10_sliding_on_plane(b, root)
		11: _build_11_sliding_on_wedge(b, root)
		12: _build_12_penetration_recovery(b)
		13: _build_13_14_plunger(b, root, false)
		14: _build_13_14_plunger(b, root, true)
		15: _build_15_30_link_chain(b)
		16: _build_16_30_link_bridge(b)
		17: _build_17_slider_crank(b)
		18: _build_18_heavy_box_rope(b)
		19: _build_19_heavy_box_swinging(b)
		92: _build_92_theo_jansen_strandbeest(b)


static func step(b, demo_id: int, tick: int, _root: Node3D) -> void:
	var ps := PhysicsServer3D
	if demo_id == 13 or demo_id == 14:
		var st: Dictionary = b.demo_state
		var dt := 1.0 / 60.0
		var t := float(tick) * dt
		if st.has("rotor_rid"):
			var ang := t * 2.0
			var rot := Basis(Vector3.UP, ang)
			var pos := Vector3(cos(ang) * 1.2, 5.0, -sin(ang) * 1.2)
			ps.body_set_state(st.rotor_rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(rot, pos))
		if st.has("crusher_rid"):
			var cy := maxf(3.0, 22.0 - t * 2.0)
			ps.body_set_state(st.crusher_rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0, cy, 0)))
	elif demo_id == 16:
		if tick > 100:
			var g := 10.0 + float(tick - 100) * 0.05
			b.set_gravity(minf(g, 35.0))
	elif demo_id == 17:
		var st: Dictionary = b.demo_state
		if st.has("crank_rid"):
			ps.body_set_state(st.crank_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3(0, 0, PI))
		if st.has("piston_rid"):
			# Constrain piston to vertical Y rail (Prismatic axis Y)
			var pxf: Transform3D = ps.body_get_state(st.piston_rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var plv: Vector3 = ps.body_get_state(st.piston_rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			pxf.origin.x = 0.0
			pxf.origin.z = 0.0
			pxf.basis = Basis.IDENTITY
			ps.body_set_state(st.piston_rid, PhysicsServer3D.BODY_STATE_TRANSFORM, pxf)
			ps.body_set_state(st.piston_rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, plv.y, 0))
			ps.body_set_state(st.piston_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	elif demo_id == 92:
		_step_92_theo_jansen_strandbeest(b, tick)


static func _build_00_falling_box(b) -> void:
	b._add_ground(20.0)
	var s = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	b._add_body(s, Transform3D(Basis.IDENTITY, Vector3(0, 8, 0)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, Color(0.20, 0.78, 0.96), 0.5, 0.1)


static func _build_01_falling_convex_on_mesh(b, root: Node3D) -> void:
	var faces: PackedVector3Array = b._build_plane_faces(20.0, 20.0, 20, 20, 0.0)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D(Basis.IDENTITY, Vector3(0, -0.01, 0)), false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.6, 0.05)
	b._add_visual_mesh(root, faces, Color(0.18, 0.24, 0.34), Transform3D(Basis.IDENTITY, Vector3(0, -0.01, 0)))

	var rot_z90 := Basis(Vector3.FORWARD, PI * 0.5)
	b._add_body(b._make_box_shape(Vector3(0.5, 0.5, 0.5)), Transform3D(Basis.IDENTITY, Vector3(5, 6, 5)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, Color(0.20, 0.80, 0.96))
	b._add_body(b._make_capsule_shape(0.5, 2.0), Transform3D(rot_z90, Vector3(5, 6, -5)), true, 1.0, b.SHAPE_CAPSULE, Vector3(1.0, 1.0, 1.0), Color(0.30, 0.88, 0.55))
	b._add_body(b._make_cylinder_convex_shape(0.5, 2.0, 16), Transform3D(rot_z90, Vector3(-5, 6, -5)), true, 1.0, b.SHAPE_CYLINDER, Vector3(1.0, 2.0, 1.0), Color(0.96, 0.62, 0.22))
	b._add_body(b._make_cone_convex_shape(0.5, 2.0, 16), Transform3D(rot_z90, Vector3(-5, 6, 5)), true, 1.0, b.SHAPE_CONE, Vector3(1.0, 2.0, 1.0), Color(0.88, 0.36, 0.68))


static func _build_02_varying_restitution(b) -> void:
	b._add_ground(12.0, 0.0, 0.5, 0.0)
	var sp = b._make_sphere_shape(0.5)
	for i in range(5):
		var r := 0.2 * float(i + 1)
		var col := Color.from_hsv(0.55 - 0.12 * float(i), 0.78, 0.95)
		b._add_body(sp, Transform3D(Basis.IDENTITY, Vector3(-5.0 + 2.5 * float(i), 8.0, 0)), true, 1.0, b.SHAPE_SPHERE, Vector3.ONE, col, 0.5, r)


static func _build_03_05_varying_friction(b, he: Vector3, spawn_y: float) -> void:
	b._add_ground(40.0, 0.0, 0.6, 0.05)
	var ramp_s = b._make_box_shape(Vector3(8.0, 0.1, 5.0))
	var ramp_xf := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(40.0)), Vector3(0, 4.5, 0))
	b._add_body(ramp_s, ramp_xf, false, 0.0, b.SHAPE_BOX, Vector3(16.0, 0.2, 10.0), Color(0.26, 0.32, 0.44), 1.0, 0.05)

	var box_s = b._make_box_shape(he)
	for i in range(5):
		var fr := pow(0.2 * float(i + 1), 2.0)
		var col := Color.from_hsv(0.08 + 0.14 * float(i), 0.78, 0.95)
		b._add_body(box_s, Transform3D(Basis.IDENTITY, Vector3(-4.0 + 2.0 * float(i), spawn_y, -2.5)), true, 1.0, b.SHAPE_BOX, he * 2.0, col, fr, 0.02)


static func _build_06_friction_test(b) -> void:
	b._add_ground(40.0, 0.0, 1.0, 0.05)
	var s = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	for i in range(24):
		var ang := TAU * float(i) / 24.0
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var col := Color.from_hsv(float(i) / 24.0, 0.72, 0.94)
		var idx: int = b._add_body(s, Transform3D(Basis.IDENTITY, dir * 5.0 + Vector3(0, 1.0, 0)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, col, 0.16, 0.02)
		PhysicsServer3D.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, dir * 10.0)


static func _build_07_tilted_box(b) -> void:
	b._add_ground(20.0)
	var s = b._make_box_shape(Vector3(2.0, 0.2, 2.0))
	var idx: int = b._add_body(s, Transform3D(Basis(Vector3.RIGHT, deg_to_rad(45.0)), Vector3(-5, 6, 0)), true, 1.0, b.SHAPE_BOX, Vector3(4.0, 0.4, 4.0), Color(0.22, 0.80, 0.96), 0.5, 0.05)
	PhysicsServer3D.body_set_state(b.body_rids[idx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(10, 0, 0))


static func _build_08_varying_slopes(b) -> void:
	b._add_ground(40.0, 0.0, 1.0, 0.02)
	var slope_s = b._make_box_shape(Vector3(1.5, 0.1, 1.5))
	var box_s = b._make_box_shape(Vector3(0.5, 0.1, 0.5))
	var low_f := [0.08, 0.18, 0.30, 0.42, 0.54, 0.66, 0.84]
	var high_f := [0.15, 0.25, 0.39, 0.50, 0.63, 0.79, 1.00]
	for i in range(7):
		var ang := float(i + 1) * PI / 28.0
		var rot := Basis(Vector3.RIGHT, ang)
		var pos := Vector3(-14.0 + 4.0 * float(i), 5.0, 0.0)
		b._add_body(slope_s, Transform3D(rot, pos), false, 0.0, b.SHAPE_BOX, Vector3(3.0, 0.2, 3.0), Color(0.28, 0.34, 0.46), 1.0, 0.02)
		var nrm := rot * Vector3.UP
		b._add_body(box_s, Transform3D(rot, pos + Vector3(-0.75, 0, 0) + nrm * 0.22), true, 1.0, b.SHAPE_BOX, Vector3(1.0, 0.2, 1.0), Color(0.95, 0.38, 0.28), low_f[i], 0.02)
		b._add_body(box_s, Transform3D(rot, pos + Vector3( 0.75, 0, 0) + nrm * 0.22), true, 1.0, b.SHAPE_BOX, Vector3(1.0, 0.2, 1.0), Color(0.24, 0.88, 0.52), high_f[i], 0.02)


static func _build_09_sliding_on_box(b) -> void:
	b._add_ground(50.0, 0.0, 0.8, 0.02)
	var rot := Basis(Vector3.RIGHT, deg_to_rad(10.0))
	var ramp_s = b._make_box_shape(Vector3(2.0, 0.1, 20.0))
	b._add_body(ramp_s, Transform3D(rot, Vector3(0, 5, 0)), false, 0.0, b.SHAPE_BOX, Vector3(4.0, 0.2, 40.0), Color(0.26, 0.34, 0.48), 0.0, 0.02)
	var base_pos := Vector3(0, 5, 0) + rot * Vector3(0, 0.35, -17.0)
	b._add_body(b._make_box_shape(Vector3(0.5, 0.2, 0.5)), Transform3D(rot, base_pos), true, 1.0, b.SHAPE_BOX, Vector3(1.0, 0.4, 1.0), Color(0.96, 0.72, 0.20), 1.0, 0.02)
	b._add_body(b._make_box_shape(Vector3(1.0, 1.0, 1.0)), Transform3D(rot, base_pos + rot * Vector3(0, 1.25, 0)), true, 25.0, b.SHAPE_BOX, Vector3(2.0, 2.0, 2.0), Color(0.20, 0.78, 0.96), 1.0, 0.02)


static func _build_10_sliding_on_plane(b, root: Node3D) -> void:
	b._add_ground(50.0, 0.0, 0.8, 0.02)
	var rot := Basis(Vector3.RIGHT, deg_to_rad(10.0))
	var faces: PackedVector3Array = b._build_plane_faces(4.0, 40.0, 2, 40, 0.0)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D(rot, Vector3(0, 5, 0)), false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.0, 0.02)
	b._add_visual_mesh(root, faces, Color(0.24, 0.34, 0.52), Transform3D(rot, Vector3(0, 5, 0)))
	var base_pos := Vector3(0, 5, 0) + rot * Vector3(0, 0.25, -17.0)
	b._add_body(b._make_box_shape(Vector3(0.5, 0.2, 0.5)), Transform3D(rot, base_pos), true, 1.0, b.SHAPE_BOX, Vector3(1.0, 0.4, 1.0), Color(0.96, 0.72, 0.20), 1.0, 0.02)
	b._add_body(b._make_box_shape(Vector3(1.0, 1.0, 1.0)), Transform3D(rot, base_pos + rot * Vector3(0, 1.25, 0)), true, 25.0, b.SHAPE_BOX, Vector3(2.0, 2.0, 2.0), Color(0.20, 0.78, 0.96), 1.0, 0.02)


static func _build_11_sliding_on_wedge(b, root: Node3D) -> void:
	b._add_ground(50.0, 0.0, 0.8, 0.02)
	var rot := Basis(Vector3.RIGHT, deg_to_rad(10.0))
	var faces: PackedVector3Array = b._build_plane_faces(4.0, 40.0, 2, 40, 0.0)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D(rot, Vector3(0, 5, 0)), false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.0, 0.02)
	b._add_visual_mesh(root, faces, Color(0.24, 0.34, 0.52), Transform3D(rot, Vector3(0, 5, 0)))
	var p0 := Vector3(0, 5, 0) + rot * Vector3(0, 0.25, -17.0)
	b._add_body(b._make_box_shape(Vector3(0.5, 0.2, 0.2)), Transform3D(rot, p0 + rot * Vector3(0, 0, -0.8)), true, 1.0, b.SHAPE_BOX, Vector3(1.0, 0.4, 0.4), Color(0.96, 0.56, 0.20), 1.0, 0.02)
	b._add_body(b._make_wedge_convex_shape(0.8, 1.0, 0.5), Transform3D(rot, p0), true, 1.0, b.SHAPE_WEDGE, Vector3(0.8, 0.5, 1.0), Color(0.88, 0.34, 0.66), 1.0, 0.02)
	b._add_body(b._make_box_shape(Vector3(1.0, 1.0, 1.0)), Transform3D(rot, p0 + rot * Vector3(0, 1.35, 0)), true, 25.0, b.SHAPE_BOX, Vector3(2.0, 2.0, 2.0), Color(0.20, 0.78, 0.96), 1.0, 0.02)


static func _build_12_penetration_recovery(b) -> void:
	b._add_ground(20.0)
	var s = b._make_box_shape(Vector3(0.5, 0.5, 0.5))
	# Deeply interpenetrating box in ground
	b._add_body(s, Transform3D(Basis.IDENTITY, Vector3(-5, 0.1, 0)), true, 1.0, b.SHAPE_BOX, Vector3.ONE, Color(0.96, 0.32, 0.28), 0.5, 0.05)
	# 5-row overlapping pyramid (15 boxes, dy=0.5 overlapping)
	for row in range(5):
		var cnt := 5 - row
		for c in range(cnt):
			var x := (float(c) - float(cnt - 1) * 0.5) * 1.0 + 2.0
			var y := 0.5 + float(row) * 0.5
			var col := Color.from_hsv(0.52 + 0.06 * float(row), 0.75, 0.92)
			b._add_body(s, Transform3D(Basis.IDENTITY, Vector3(x, y, 0)), true, 10.0, b.SHAPE_BOX, Vector3.ONE, col, 0.5, 0.05)


static func _build_13_14_plunger(b, root: Node3D, use_ccd: bool) -> void:
	var faces: PackedVector3Array = b._build_plane_faces(20.0, 20.0, 20, 20, 0.0)
	var ms = b._make_concave_mesh_shape(faces)
	b._add_body(ms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.4, 0.05)
	b._add_visual_mesh(root, faces, Color(0.18, 0.24, 0.34))

	# Inverted open cone funnel (10-slice triangle mesh, radius 6 at top y=10, apex at y=0)
	var cone_faces := PackedVector3Array()
	var slices := 10
	var apex := Vector3(0, 0.2, 0)
	for i in range(slices):
		var a0 := TAU * float(i) / float(slices)
		var a1 := TAU * float(i + 1) / float(slices)
		var p0 := Vector3(cos(a0) * 6.0, 10.2, sin(a0) * 6.0)
		var p1 := Vector3(cos(a1) * 6.0, 10.2, sin(a1) * 6.0)
		cone_faces.append(apex); cone_faces.append(p0); cone_faces.append(p1)
	var cms = b._make_concave_mesh_shape(cone_faces)
	b._add_body(cms, Transform3D.IDENTITY, false, 0.0, -1, Vector3.ONE, Color.WHITE, 0.1, 0.05)
	b._add_visual_mesh(root, cone_faces, Color(0.28, 0.36, 0.52, 0.75))

	# 100 dynamic boxes spiraled inside cone
	var bs = b._make_box_shape(Vector3(0.2, 0.2, 0.2))
	for i in range(100):
		var ang := float(i) * 0.65
		var rad := 0.8 + float(i % 10) * 0.28
		var y := 3.5 + float(i) * 0.11
		var col := Color.from_hsv(0.05 + 0.5 * (float(i) / 100.0), 0.78, 0.95)
		b._add_body(bs, Transform3D(Basis.IDENTITY, Vector3(cos(ang) * rad, y, sin(ang) * rad)), true, 1.0, b.SHAPE_BOX, Vector3(0.4, 0.4, 0.4), col, 0.0, 0.05, 0.0, 0.0, 1, 1, use_ccd)

	# Kinematic rotor & crusher
	var r_idx: int = b._add_body(b._make_box_shape(Vector3(1.2, 2.5, 0.08)), Transform3D(Basis.IDENTITY, Vector3(1.2, 5.0, 0)), false, 0.0, b.SHAPE_BOX, Vector3(2.4, 5.0, 0.16), Color(0.96, 0.40, 0.24), 0.3, 0.05, 0.0, 0.0, 1, 1, false, true)
	var c_idx: int = b._add_body(b._make_box_shape(Vector3(6.0, 0.15, 6.0)), Transform3D(Basis.IDENTITY, Vector3(0, 22.0, 0)), false, 0.0, b.SHAPE_BOX, Vector3(12.0, 0.3, 12.0), Color(0.96, 0.78, 0.22), 0.3, 0.05, 0.0, 0.0, 1, 1, false, true)
	b.demo_state["rotor_rid"] = b.body_rids[r_idx]
	b.demo_state["crusher_rid"] = b.body_rids[c_idx]


static func _build_15_30_link_chain(b) -> void:
	var gidx: int = b._add_ground(20.0)
	var link_s = b._make_box_shape(Vector3(0.4, 0.08, 0.2))
	var prev_rid: RID = b.body_rids[gidx]
	for i in range(30):
		var col := Color.from_hsv(0.55 + 0.01 * float(i), 0.75, 0.94)
		var idx: int = b._add_body(link_s, Transform3D(Basis.IDENTITY, Vector3(-0.5 - float(i), 40.0, 0.0)), true, 1.0, b.SHAPE_BOX, Vector3(0.8, 0.16, 0.4), col, 0.5, 0.05)
		b._add_hinge_joint(prev_rid, b.body_rids[idx], Vector3(-float(i), 40.0, 0.0), Vector3.BACK, 0.18, true)
		prev_rid = b.body_rids[idx]


static func _build_16_30_link_bridge(b) -> void:
	b._add_ground(24.0)
	# Reference bar
	b._add_body(b._make_box_shape(Vector3(20.0, 0.2, 0.2)), Transform3D(Basis.IDENTITY, Vector3(0, 15.0, -5.0)), false, 0.0, b.SHAPE_BOX, Vector3(40.0, 0.4, 0.4), Color(0.35, 0.40, 0.50))
	var link_s = b._make_box_shape(Vector3(0.4, 0.08, 0.4))
	var prev_rid: RID
	for i in range(30):
		var is_end := (i == 0 or i == 29)
		var col := Color(0.88, 0.35, 0.26) if is_end else Color.from_hsv(0.10 + 0.008 * float(i), 0.75, 0.92)
		var idx: int = b._add_body(link_s, Transform3D(Basis.IDENTITY, Vector3(-0.5 - float(i) + 15.0, 20.0, 0.0)), not is_end, 10.0, b.SHAPE_BOX, Vector3(0.8, 0.16, 0.8), col, 0.6, 0.02)
		if i > 0:
			b._add_hinge_joint(prev_rid, b.body_rids[idx], Vector3(-float(i) + 15.0, 20.0, 0.0), Vector3.BACK, 0.30, true)
		prev_rid = b.body_rids[idx]
	# 10 payload boxes dropped onto bridge
	var pay_s = b._make_box_shape(Vector3(0.6, 0.2, 0.3))
	for i in range(10):
		b._add_body(pay_s, Transform3D(Basis.IDENTITY, Vector3(-9.0 + 2.0 * float(i), 25.0, 0.0)), true, 10.0, b.SHAPE_BOX, Vector3(1.2, 0.4, 0.6), Color(0.20, 0.80, 0.96), 0.6, 0.02)


static func _build_17_slider_crank(b) -> void:
	var gidx: int = b._add_ground(20.0)
	var crank_idx: int = b._add_body(b._make_box_shape(Vector3(0.5, 2.0, 0.5)), Transform3D(Basis.IDENTITY, Vector3(0, 7, 0)), true, 10.0, b.SHAPE_BOX, Vector3(1.0, 4.0, 1.0), Color(0.95, 0.42, 0.24))
	var foll_idx: int = b._add_body(b._make_box_shape(Vector3(0.5, 4.0, 0.5)), Transform3D(Basis.IDENTITY, Vector3(0, 13, 0)), true, 10.0, b.SHAPE_BOX, Vector3(1.0, 8.0, 1.0), Color(0.95, 0.76, 0.22))
	var pist_idx: int = b._add_body(b._make_box_shape(Vector3(1.5, 1.5, 1.5)), Transform3D(Basis.IDENTITY, Vector3(0, 17, 0)), true, 10.0, b.SHAPE_BOX, Vector3(3.0, 3.0, 3.0), Color(0.24, 0.84, 0.54))
	b._add_body(b._make_box_shape(Vector3(1.5, 1.5, 1.5)), Transform3D(Basis.IDENTITY, Vector3(0, 23, 0)), true, 5.0, b.SHAPE_BOX, Vector3(3.0, 3.0, 3.0), Color(0.20, 0.78, 0.96))

	b._add_hinge_joint(b.body_rids[gidx], b.body_rids[crank_idx], Vector3(0, 5, 0), Vector3.BACK, 0.4, true)
	b._add_hinge_joint(b.body_rids[crank_idx], b.body_rids[foll_idx], Vector3(0, 9, 0), Vector3.BACK, 0.4, true)
	b._add_hinge_joint(b.body_rids[foll_idx], b.body_rids[pist_idx], Vector3(0, 17, 0), Vector3.BACK, 0.4, true)
	b.demo_state["crank_rid"] = b.body_rids[crank_idx]
	b.demo_state["piston_rid"] = b.body_rids[pist_idx]


static func _build_18_heavy_box_rope(b) -> void:
	b._add_ground(20.0)
	var sp = b._make_sphere_shape(0.5)
	var hb = b._make_box_shape(Vector3(0.75, 0.75, 0.75))
	var prev_rid: RID
	for i in range(4):
		var is_top := (i == 0)
		var is_heavy := (i == 3)
		var mass := 500.0 if is_heavy else 1.0
		var col := Color(0.45, 0.52, 0.62) if is_top else (Color(0.96, 0.30, 0.24) if is_heavy else Color(0.96, 0.78, 0.24))
		var sc := Vector3(1.5, 1.5, 1.5) if is_heavy else Vector3.ONE
		var shp = hb if is_heavy else sp
		var grp: int = b.SHAPE_BOX if is_heavy else b.SHAPE_SPHERE
		var idx: int = b._add_body(shp, Transform3D(Basis.IDENTITY, Vector3(0, 15.0 - 2.0 * float(i), 0)), not is_top, mass, grp, sc, col)
		if i > 0:
			b._add_pin_joint(prev_rid, b.body_rids[idx], Vector3(0, 16.0 - 2.0 * float(i), 0), true)
		prev_rid = b.body_rids[idx]


static func _build_19_heavy_box_swinging(b) -> void:
	b._add_ground(20.0)
	var sp = b._make_sphere_shape(0.5)
	var hb = b._make_box_shape(Vector3(0.75, 0.75, 0.75))
	var prev_rid: RID
	for i in range(4):
		var is_top := (i == 0)
		var is_heavy := (i == 3)
		var mass := 500.0 if is_heavy else 1.0
		var col := Color(0.45, 0.52, 0.62) if is_top else (Color(0.96, 0.30, 0.24) if is_heavy else Color(0.96, 0.78, 0.24))
		var sc := Vector3(1.5, 1.5, 1.5) if is_heavy else Vector3.ONE
		var shp = hb if is_heavy else sp
		var grp: int = b.SHAPE_BOX if is_heavy else b.SHAPE_SPHERE
		var idx: int = b._add_body(shp, Transform3D(Basis.IDENTITY, Vector3(2.0 * float(i), 15.0, 0)), not is_top, mass, grp, sc, col)
		if i > 0:
			b._add_pin_joint(prev_rid, b.body_rids[idx], Vector3(2.0 * float(i) - 1.0, 15.0, 0), true)
		prev_rid = b.body_rids[idx]


# ---------------------------------------------------------------------------
# #92 Theo Jansen Strandbeest (Exact 13 Holy Numbers)
# - 64 dynamic box rigid bodies (1 chassis + 3 cranks m + 6 legs x 10 links b..k)
# - 63 Hinge joints (3 motorized cranks + 60 link roots) + 30 Ball/Pin loop closers
# - Gravity (-9.81 m/s^2) + Ground Coulomb friction (mu = 0.85, restitution = 0.02)
# ---------------------------------------------------------------------------
const JANSEN_A := 38.0
const JANSEN_B := 41.5
const JANSEN_C := 39.3
const JANSEN_D := 40.1
const JANSEN_E := 55.8
const JANSEN_F := 39.4
const JANSEN_G := 36.7
const JANSEN_H := 65.7
const JANSEN_I := 49.0
const JANSEN_J := 50.0
const JANSEN_K := 61.9
const JANSEN_L := 7.8
const JANSEN_M := 15.0
const JANSEN_SCALE := 0.035
const JANSEN_OMEGA := -1.8


static func _jansen_circle_intersect(p0: Vector2, r0: float, p1: Vector2, r1: float, sgn: float) -> Vector2:
	var d := p1 - p0
	var dist := d.length()
	if dist < 1e-6:
		return p0
	var inv_d := 1.0 / dist
	var a := (r0 * r0 - r1 * r1 + dist * dist) * 0.5 * inv_d
	var h2 := maxf(0.0, r0 * r0 - a * a)
	var h := sqrt(h2)
	var m := p0 + d * (a * inv_d)
	return Vector2(m.x + sgn * (-d.y) * h * inv_d, m.y + sgn * d.x * h * inv_d)


static func _jansen_solve_leg(theta: float, dir: float) -> Dictionary:
	var S := JANSEN_SCALE
	var O := Vector2.ZERO
	var A := Vector2(dir * JANSEN_A * S, -JANSEN_L * S)
	var P := Vector2(JANSEN_M * S * cos(theta), JANSEN_M * S * sin(theta))
	var B := _jansen_circle_intersect(A, JANSEN_B * S, P, JANSEN_J * S, -dir)
	var D := _jansen_circle_intersect(A, JANSEN_C * S, P, JANSEN_K * S, +dir)
	var C := _jansen_circle_intersect(A, JANSEN_D * S, B, JANSEN_E * S, -dir)
	var E := _jansen_circle_intersect(C, JANSEN_F * S, D, JANSEN_G * S, +dir)
	var F := _jansen_circle_intersect(D, JANSEN_I * S, E, JANSEN_H * S, -dir)
	return {"O": O, "A": A, "P": P, "B": B, "C": C, "D": D, "E": E, "F": F}


static func _build_92_theo_jansen_strandbeest(b) -> void:
	b.set_gravity(9.81)
	var mu := 0.72
	var rest := 0.02
	# Ground (layer=1, mask=1 so only FootTri on layer=2/mask=1 collides with ground; upper links mask=0)
	var gs = b._make_box_shape(Vector3(80.0, 0.5, 30.0))
	b._add_body(gs, Transform3D(Basis.IDENTITY, Vector3(20.0, -0.5, 0.0)), false, 0.0, b.SHAPE_BOX, Vector3(160.0, 1.0, 60.0), Color(0.20, 0.24, 0.30), mu, rest, 0.0, 0.0, 1, 1)

	var station_z := [-2.20, -0.75, 0.75, 2.20]
	var station_phase := [0.0, PI, PI, 0.0]
	var bar_hy := 0.095
	var bar_hz := 0.095
	var end_pad := 0.045

	var min_foot_y := 0.0
	for s in range(4):
		for side in range(2):
			var dir := -1.0 if side == 0 else 1.0
			var leg := _jansen_solve_leg(station_phase[s], dir)
			min_foot_y = minf(min_foot_y, leg.F.y)
	var origin_y := -min_foot_y + bar_hy + 0.03

	var col_chassis := Color(0.18, 0.28, 0.46)
	var col_crank   := Color(0.96, 0.76, 0.16)
	var col_coupler := Color(0.95, 0.50, 0.16)
	var col_upper   := Color(0.16, 0.78, 0.88)
	var col_rodf    := Color(0.22, 0.82, 0.46)
	var col_lower   := Color(0.88, 0.32, 0.26)

	var make_bar := func(p0: Vector2, p1: Vector2, z_pos: float, hy: float, hz: float, mass: float, col: Color, ground_contact: bool) -> RID:
		var dv := p1 - p0
		var seg_len := dv.length()
		var ang := atan2(dv.y, dv.x)
		var mid := (p0 + p1) * 0.5
		var hx := 0.5 * seg_len + end_pad
		var shp = b._make_box_shape(Vector3(hx, hy, hz))
		var xf := Transform3D(Basis(Vector3.BACK, ang), Vector3(mid.x, origin_y + mid.y, z_pos))
		var mask_bits := 1 if ground_contact else 0
		var f_mu := mu if ground_contact else 0.0
		var idx: int = b._add_body(shp, xf, true, mass, b.SHAPE_BOX, Vector3(hx * 2.0, hy * 2.0, hz * 2.0), col, f_mu, rest, 0.10, 0.35, 2, mask_bits)
		return b.body_rids[idx]

	var make_triangle := func(v0: Vector2, v1: Vector2, v2: Vector2, z_pos: float, hy: float, hz: float, mass: float, col: Color, ground_contact: bool) -> RID:
		var seg_a := [v0, v1, v2]
		var seg_b := [v1, v2, v0]
		var sum_l := 0.0
		var centroid := Vector2.ZERO
		var lens: Array[float] = []
		var mids: Array[Vector2] = []
		var angs: Array[float] = []
		for e in range(3):
			var dv: Vector2 = seg_b[e] - seg_a[e]
			var seg_len := dv.length()
			var mid: Vector2 = (seg_a[e] + seg_b[e]) * 0.5
			lens.append(seg_len)
			mids.append(mid)
			angs.append(atan2(dv.y, dv.x))
			centroid += mid * seg_len
			sum_l += seg_len
		if sum_l > 1e-6:
			centroid /= sum_l
		var specs: Array[Dictionary] = []
		for e in range(3):
			var hx := 0.5 * lens[e] + end_pad
			var shp = b._make_box_shape(Vector3(hx, hy, hz))
			var local_xf := Transform3D(Basis(Vector3.BACK, angs[e]), Vector3(mids[e].x - centroid.x, mids[e].y - centroid.y, 0.0))
			specs.append({
				"shape": shp,
				"local_xf": local_xf,
				"group": b.SHAPE_BOX,
				"scale": Vector3(hx * 2.0, hy * 2.0, hz * 2.0),
				"color": col,
			})
		var xf := Transform3D(Basis.IDENTITY, Vector3(centroid.x, origin_y + centroid.y, z_pos))
		var mask_bits := 1 if ground_contact else 0
		var f_mu := mu if ground_contact else 0.0
		var idx: int = b._add_compound_body(specs, xf, true, mass, f_mu, rest, 0.10, 0.35, false, 2, mask_bits)
		return b.body_rids[idx]

	# Chassis rigid body (encodes Holy Numbers a=38.0 and l=7.8)
	var ch_he := Vector3(JANSEN_A * JANSEN_SCALE + 0.14, 0.24, 2.52)
	var ch_idx: int = b._add_body(
		b._make_box_shape(ch_he),
		Transform3D(Basis.IDENTITY, Vector3(0.0, origin_y - 0.5 * JANSEN_L * JANSEN_SCALE, 0.0)),
		true, 16.0, b.SHAPE_BOX, ch_he * 2.0, col_chassis, 0.0, rest, 0.10, 0.30, 2, 0
	)
	var chassis_rid: RID = b.body_rids[ch_idx]
	var crank_rids: Array[RID] = []

	for s in range(4):
		var z_st: float = station_z[s]
		var th: float = station_phase[s]
		var O := Vector2.ZERO
		var P := Vector2(JANSEN_M * JANSEN_SCALE * cos(th), JANSEN_M * JANSEN_SCALE * sin(th))
		var crank_rid: RID = make_bar.call(O, P, z_st, 0.095, 0.22, 2.0, col_crank, false)
		b._add_hinge_joint(chassis_rid, crank_rid, Vector3(0.0, origin_y, z_st), Vector3.BACK, 0.2, true)
		crank_rids.append(crank_rid)

		var z_mirror := 1.0 if s < 2 else -1.0
		for side in range(2):
			var dir := -1.0 if side == 0 else 1.0
			var z_leg := z_st + z_mirror * (-0.20 if side == 0 else 0.20)
			var n := _jansen_solve_leg(th, dir)

			# Upper rigid box-triangle A-B-C (Holy Numbers b=41.5, d=40.1, e=55.8)
			var upper_rid: RID = make_triangle.call(n.A, n.B, n.C, z_leg, bar_hy, bar_hz, 2.6, col_upper, false)
			# Lower rocker box c (A->D, Holy Number c=39.3), wider cross-section for high torsional inertia
			var c_rid: RID     = make_bar.call(n.A, n.D, z_leg, 0.115, 0.140, 2.6, col_upper, false)
			# Lower rigid foot box-triangle D-E-F (Holy Numbers g=36.7, h=65.7, i=49.0) with ground friction
			var foot_rid: RID  = make_triangle.call(n.D, n.E, n.F, z_leg, 0.080, 0.080, 1.6, col_lower, true)
			# 3 coupler box rods: j (P->B, 50.0), k (P->D, 61.9), f (C->E, 39.4)
			var j_rid: RID     = make_bar.call(n.P, n.B, z_leg, bar_hy, bar_hz, 1.2, col_coupler, false)
			var k_rid: RID     = make_bar.call(n.P, n.D, z_leg, bar_hy, bar_hz, 1.2, col_coupler, false)
			var f_rid: RID     = make_bar.call(n.C, n.E, z_leg, bar_hy, bar_hz, 1.2, col_rodf,    false)

			var a3 := Vector3(n.A.x, origin_y + n.A.y, z_leg)
			var p3 := Vector3(n.P.x, origin_y + n.P.y, z_leg)
			var b3 := Vector3(n.B.x, origin_y + n.B.y, z_leg)
			var c3 := Vector3(n.C.x, origin_y + n.C.y, z_leg)
			var d3 := Vector3(n.D.x, origin_y + n.D.y, z_leg)
			var e3 := Vector3(n.E.x, origin_y + n.E.y, z_leg)

			# 3 Hinge joints per leg keep the primary skeleton strictly planar
			b._add_hinge_joint(chassis_rid, upper_rid, a3, Vector3.BACK, 0.12, true)
			b._add_hinge_joint(chassis_rid, c_rid,     a3, Vector3.BACK, 0.12, true)
			b._add_hinge_joint(c_rid,       foot_rid,  d3, Vector3.BACK, 0.12, true)

			# 6 Ball/Pin joints per leg attach both ends of coupler rods (j, k, f)
			b._add_pin_joint(crank_rid, j_rid,     p3, true)
			b._add_pin_joint(j_rid,     upper_rid, b3, true)
			b._add_pin_joint(crank_rid, k_rid,     p3, true)
			b._add_pin_joint(k_rid,     c_rid,     d3, true)
			b._add_pin_joint(upper_rid, f_rid,     c3, true)
			b._add_pin_joint(f_rid,     foot_rid,  e3, true)

	b.demo_state["jansen_chassis"] = chassis_rid
	b.demo_state["jansen_cranks"] = crank_rids
	b.demo_state["jansen_phases"] = station_phase
	b.demo_state["jansen_tau_i"] = [0.0, 0.0, 0.0, 0.0]


static func _step_92_theo_jansen_strandbeest(b, _tick: int) -> void:
	var st: Dictionary = b.demo_state
	if not st.has("jansen_chassis"):
		return
	var ps := PhysicsServer3D
	var dt := 1.0 / 60.0
	var chassis_rid: RID = st["jansen_chassis"]
	var crank_rids: Array = st["jansen_cranks"]
	var phases: Array = st["jansen_phases"]
	var tau_i: Array = st["jansen_tau_i"]
	var ch_xf: Transform3D = ps.body_get_state(chassis_rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var ch_av: Vector3 = ps.body_get_state(chassis_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
	var z_ax := ch_xf.basis.z.normalized()
	var inv_ch_basis := ch_xf.basis.inverse()

	# Compute circular-mean base phase across the 4 cranks so inter-crank sync adds zero net chassis torque
	var sum_c := 0.0
	var sum_s := 0.0
	var raw_angs: Array[float] = []
	var rel_omegas: Array[float] = []
	for i in range(crank_rids.size()):
		var cr_rid: RID = crank_rids[i]
		var cr_xf: Transform3D = ps.body_get_state(cr_rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var cr_av: Vector3 = ps.body_get_state(cr_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
		var local_x := inv_ch_basis * cr_xf.basis.x
		var raw_ang := atan2(local_x.y, local_x.x)
		var base_ang := raw_ang - float(phases[i])
		sum_c += cos(base_ang)
		sum_s += sin(base_ang)
		raw_angs.append(raw_ang)
		rel_omegas.append((cr_av - ch_av).dot(z_ax))
	var mean_base := atan2(sum_s, sum_c)

	for i in range(crank_rids.size()):
		var err_w := JANSEN_OMEGA - rel_omegas[i]
		var ti := clampf(float(tau_i[i]) + 180.0 * err_w * dt, -150.0, 150.0)
		tau_i[i] = ti
		var sync_err := wrapf((mean_base + float(phases[i])) - raw_angs[i], -PI, PI)
		# Smooth PI velocity motor + zero-sum phase lock (within dt=1/60s stability bound & righting moment)
		var tau := clampf(ti + 12.0 * err_w + 40.0 * sync_err, -180.0, 180.0)
		var imp := z_ax * (tau * dt)
		ps.body_apply_torque_impulse(crank_rids[i], imp)
		ps.body_apply_torque_impulse(chassis_rid, -imp)
