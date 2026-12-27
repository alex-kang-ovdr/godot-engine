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
		for mode in ["B", "C"]:
			var folded: bool = mode == "C"
			check(lab.set_chest_mode(mode), "mode")
			lab.toggle_arm_fold()
			if folded:
				check(lab.idle.clip_index == lab.idle.ARM_FOLD, "arm-fold clip")
			var d = lab.dynamics
			check(lab.arm_fold_enabled and d.arm_shapes.size() == 36 and d._drivers.size() == 36, "native arm collider drivers")
			check(d.tune_motion({"sync":0.35}) and is_equal_approx(d.bone_options.sync, 0.35), "native SyncGain update")
			check(d.tune_motion({"sync":1.0}), "native SyncGain restore")
			if mode == "C":
				check(d.columns == (14 if role == "tachy" else 7) and d.rows == 8 and d.surface_rest.size() == (224 if role == "tachy" else 112), "both fitted grids")
				for k in d.rest.size():
					var mirrored: Vector3 = d.surface_rest[k] * Vector3(-1,1,1)
					check(mirrored.is_equal_approx(d.surface_rest[k + d.rest.size()]), "asymmetric bind surface")
				var shell_error := 0.0
				for point in d.rest:
					shell_error += absf(point.distance_to(d.shell_center) - d.shell_radius)
				check(shell_error / d.rest.size() < 0.006, "garment sphere fit")
				check(d.patches[0].solver.get_collision_set() == d.bone_solver.get_collision_set(), "shared colliders")
			var peak_tip := 0.0
			var closest_surface := INF
			for f in 300:
				lab.pose(1.0 / 60.0)
				peak_tip = maxf(peak_tip, maxf(d.offsets[0].length(),d.offsets[1].length()))
				if folded:
					var stats: Dictionary = d.soft_stats()
					check(stats.get("regions", 0) == 2 and is_finite(stats.volumeError), "volume regions")
					# Evaluate the held fold separately from the moving approach.
					if f >= 120 and f < 180:
						check(stats.volumeError < 0.02, "held volume error")
					var axis: Vector3 = (d._inputs[0].origin - d._inputs[1].origin).normalized()
					var points: PackedVector3Array = d.patches[0].points
					for j in [1, 3]:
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
						if k % d.columns == 0: continue
						inner_left = minf(inner_left, points[k].dot(axis))
						inner_right = maxf(inner_right, points[k + d.rest.size()].dot(axis))
					check(inner_left - inner_right > 0.0014, "folded volume overlap")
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
					check(d.offsets[i].is_finite() and d.offsets[i].length() <= d.profile.travel + 0.00001, "travel")
				if f == 149:
					if folded:
						var wrist_height := 0.0
						var elbow_height := 0.0
						for index in [2, 7]:
							wrist_height += lab.actor.rig.get_bone_global_pose(arm_ids[index]).origin.y * 0.5
						for index in [1, 6]:
							elbow_height += lab.actor.rig.get_bone_global_pose(arm_ids[index]).origin.y * 0.5
						if role == "tachy":
							var right_hand: Vector3 = lab.actor.rig.get_bone_global_pose(arm_ids[7]).origin
							var right_elbow: Vector3 = lab.actor.rig.get_bone_global_pose(arm_ids[6]).origin
							check(right_hand.y > right_elbow.y + 0.06, "supporting wrist height")
						else:
							check(wrist_height > elbow_height + 0.06, "folded wrist height")
					lab.toggle_chest_debug()
					check(lab.chest_debug.mesh.get_surface_count() == 1, "debug mesh")
					lab.toggle_chest_debug()
			if folded:
				print(role, " forearm gap mm=", closest_surface * 1000.0)
				# Tachy supports with the palm. The glove test measures its contact.
				check(closest_surface > 0 and (role == "tachy" or closest_surface < 0.004), "forearm clearance")
			lab.set_turn(37)
			lab.pose(0.0)
			lab.set_turn(0)
			lab.toggle_arm_fold()
			check(peak_tip > 0.001, "missing native arm contact response")
			print(role, mode, " peak_tip_mm=", peak_tip * 1000)
	print("FAIL" if failed else "PASS arm fold")
	quit(1 if failed else 0)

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
