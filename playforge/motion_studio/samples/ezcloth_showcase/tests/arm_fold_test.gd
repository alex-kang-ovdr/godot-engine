extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
var failed := false

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok and not failed:
		push_error(label)
		failed = true

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	for role in ["eve", "tachy"]:
		if lab.role != role:
			lab.load_actor(role)
		var arm_ids := PackedInt32Array()
		for side in ["L", "R"]:
			for part in ["UpperArm", "Forearm", "Hand", "Finger2", "Finger22"]:
				arm_ids.append(lab.actor.rig.find_bone("Bip001-" + side + "-" + part))
		check(not arm_ids.has(-1), "missing arm markers")
		var folded_height := 0.0
		for trial in ["B", "C", "crossed"]:
			var crossed: bool = trial == "crossed"
			var mode: String = "C" if crossed else trial
			check(lab.set_chest_mode(mode), "mode")
			lab.toggle_arm_fold()
			if crossed:
				lab.gizmo("motion")
				check(lab.idle.clip_index == lab.idle.ARMS_CROSSED, "crossed clip")
			var d = lab.dynamics
			check(lab.arm_fold_enabled and d.arm_shapes.size() == 6, "arm setup")
			if mode == "C":
				check(d.columns == 7 and d.rows == 8 and d.surface_rest.size() == 112, "both fitted grids")
				for k in d.rest.size():
					var mirrored: Vector3 = d.surface_rest[k] * Vector3(-1,1,1)
					check(mirrored.is_equal_approx(d.surface_rest[k + d.rest.size()]), "asymmetric bind surface")
				var shell_error := 0.0
				for point in d.rest:
					shell_error += absf(point.distance_to(d.shell_center) - d.shell_radius)
				check(shell_error / d.rest.size() < 0.006, "garment sphere fit")
				check(d.patches[0].solver.get_collision_set() == d.bone_solver.get_collision_set(), "shared colliders")
			var peak := 0.0
			var previous := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
			var closest_surface := INF
			for f in 300:
				lab.pose(1.0 / 60.0)
				if crossed:
					if f == 0:
						_check_palm_sync(d)
					var stats: Dictionary = d.soft_stats()
					check(stats.get("regions", 0) == 2 and stats.get("volumeError", INF) < 0.02, "volume error")
					var axis: Vector3 = (d._inputs[0].origin - d._inputs[1].origin).normalized()
					var points: PackedVector3Array = d.patches[0].points
					for j in [1, 4]:
						var inv: Transform3D = d.arm_poses[j].inverse()
						var shape: Dictionary = d.arm_shapes[j]
						for k in points.size():
							if d.surface_weights[k % d.rest.size()] == 0.0:
								continue
							var p := inv * points[k]
							var t := clampf(p.y / shape.height + 0.5, 0, 1)
							p.y -= (t - 0.5) * shape.height
							closest_surface = minf(closest_surface, p.length() - lerpf(shape.radius, shape.endRadius, t))
					var inner_left := INF
					var inner_right := -INF
					for k in d.rest.size():
						inner_left = minf(inner_left, points[k].dot(axis))
						inner_right = maxf(inner_right, points[k + d.rest.size()].dot(axis))
					check(inner_left - inner_right > 0.0014, "crossed volume overlap")
				if mode == "C":
					check(_arm_clearance(lab.actor.rig, arm_ids) > 0.002, "arm overlap at frame %d" % f)
				# Compare animation anchors before any asymmetric contact response.
				var chest: Transform3D = d.rig.global_transform * d.rig.get_bone_global_pose(d.spine) * d.rig.get_bone_global_rest(d.spine).affine_inverse()
				var left: Transform3D = chest.affine_inverse() * d._inputs[0]
				var right: Transform3D = chest.affine_inverse() * d._inputs[1]
				var mirror := Vector3(-1, 1, 1)
				check((left.origin * mirror).distance_to(right.origin) < 0.0001, "uneven chest anchors")
				check((left.basis.z * mirror).angle_to(right.basis.z) < deg_to_rad(0.5), "uneven chest axes")
				for i in 2:
					var shift: Vector3 = d._inputs[i].basis.transposed() * d.sync_shift[i]
					if crossed:
						check(shift.distance_to(previous[i]) < 0.005, "abrupt support")
						previous[i] = shift
					peak = maxf(peak, shift.length())
					check(d.offsets[i].is_finite() and d.offsets[i].length() <= d.profile.travel + 0.00001, "travel")
					if f == 149:
						print(role, mode, " side=", i, " sync_mm=", shift * 1000, " tip_mm=", d.offsets[i] * 1000)
						check(shift.y > 0.001 and shift.x * (-1 if i == 0 else 1) > 0.001, "inward lift")
						check(shift.z < -0.001, "missing upper-arm response")
						if crossed:
							check(shift.y > 0.016 and shift.y < 0.022, "upper-arm lift outside range")
					if f < 25 or f >= 285:
						check(shift.length() < 0.0001, "sync did not release")
				if f == 149:
					var height := 0.0
					for index in [2, 7]:
						height += lab.actor.rig.get_bone_global_pose(arm_ids[index]).origin.y * 0.5
					if crossed:
						check(height < folded_height - 0.025 and height > folded_height - 0.045, "crossed wrist height")
					else:
						folded_height = height
					lab.toggle_chest_debug()
					check(lab.chest_debug.mesh.get_surface_count() == 1, "debug mesh")
					lab.toggle_chest_debug()
			if crossed:
				print(role, " forearm gap mm=", closest_surface * 1000.0)
				check(closest_surface > 0 and closest_surface < 0.004, "particle contact fit")
			lab.set_turn(37)
			lab.pose(0.0)
			for i in 2:
				check(d.sync_shift[i].length() < 0.0001, "turn produced false contact")
			lab.set_turn(0)
			lab.toggle_arm_fold()
			print(role, mode, " peak_sync_mm=", peak * 1000)
	print("FAIL" if failed else "PASS arm fold")
	quit(1 if failed else 0)

# A palm 5 mm outside the opposite chest must not trigger an anticipatory push.
func _check_palm_sync(d) -> void:
	for i in 2:
		check(d._drivers.size() == 8, "six collider poses plus two Sync drivers")
		var original: Vector3 = d._upper_world[i]
		var opposite: Vector3 = d._sync_driver(1-i)
		d._upper_world[i] = d._inputs[i] * Vector3(0.08, -0.05, 0.03)
		check(d._sync_driver(i).length() > 0.01, "upper arm did not engage")
		check(d._sync_driver(1-i).is_equal_approx(opposite), "cross-side Sync")
		d._upper_world[i] = original
		var forearm: Transform3D = d.arm_poses[i*3+1]
		var own: Vector3 = d._sync_driver(i)
		d.arm_poses[i*3+1] = d._inputs[i].translated_local(d.surface_rest[i * d.rest.size() + d.samples[0]])
		check(d._sync_driver(i).is_equal_approx(own) and d._sync_driver(1-i).is_equal_approx(opposite), "forearm drove Sync")
		d.arm_poses[i*3+1] = forearm
		var hand := 2 if i == 0 else 5
		var saved: Transform3D = d.arm_poses[hand]
		var wrist: Vector3 = (d.rig.global_transform * d.rig.get_bone_global_pose(d._arm_ids[hand])).origin
		check(saved.origin.distance_to(wrist) > 0.025, "hand collider centred on wrist")
		var side := 1 - i
		var before: Vector3 = d._sync_driver(side)
		var input: Transform3D = d._inputs[side]
		var z: float = d.lever_length + d.CONTACT_RADIUS + d.arm_shapes[hand].radius + 0.005
		d.arm_poses[hand] = input.translated_local(Vector3(0, 0, z))
		check(before.is_equal_approx(d._sync_driver(side)), "ghost palm contact")
		d.arm_poses[hand] = saved

# Sample the glove through the middle finger as well as the two arm links.
func _arm_clearance(rig: Skeleton3D, ids: PackedInt32Array) -> float:
	const RADII := [0.049, 0.038, 0.036, 0.035, 0.017]
	var points := PackedVector3Array()
	for id in ids:
		points.append(rig.get_bone_global_pose(id).origin)
	var minimum := INF
	for i in 4:
		for j in 4:
			var a := points[i]
			var b := points[i + 1]
			var c := points[j + 5]
			var d := points[j + 6]
			var pair := Geometry3D.get_closest_points_between_segments(a, b, c, d)
			var r1 := lerpf(RADII[i], RADII[i + 1], a.distance_to(pair[0]) / a.distance_to(b))
			var r2 := lerpf(RADII[j], RADII[j + 1], c.distance_to(pair[1]) / c.distance_to(d))
			minimum = minf(minimum, pair[0].distance_to(pair[1]) - r1 - r2)
	return minimum
