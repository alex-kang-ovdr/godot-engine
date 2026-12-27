extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
var failed := false

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok and not failed:
		push_error(message)
		failed = true

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	for role in ["eve", "tachy"]:
		if lab.role != role: lab.load_actor(role)
		check(lab.set_chest_mode("B"), role + " chest setup")
		var d = lab.dynamics
		check(d.arm_shapes.size() == 36, role + " expected four arm links and two five-finger hands")
		check(d._drivers.size() == d.arm_shapes.size() and d.garment_shapes.size() == 38, role + " driver layout")
		var boxes := 0
		var capsules := 0
		for shape in d.arm_shapes:
			if shape.type == "box": boxes += 1
			if shape.type == "capsule": capsules += 1
		check(boxes == 2 and capsules == 24, role + " palm/finger shape counts")
		for side in 2:
			var hand = d._hands[side]
			check(hand.shapes.size() == 16 and hand.shapes[0].type == "box", role + " palm shape")
			var fingers := {}
			for i in range(1, hand.shapes.size()):
				var id: int = hand.bones[i]
				var name: String = d.rig.get_bone_name(id)
				fingers[name.substr(name.rfind("Finger") + 6, 1)] = true
			check(fingers.size() == 5, role + " all five fingers represented")
			for i in range(1, hand.shapes.size()):
				var thumb := i <= 3
				var shape: Dictionary = hand.shapes[i]
				check(shape.type == ("taperedCapsule" if thumb else "capsule"), role + " hand %d finger shape %d" % [side, i])
				if thumb:
					check(shape.radius > shape.endRadius and shape.endRadius > 0.0, role + " hand %d thumb taper %d" % [side, i])
					if i < 3:
						check(hand.children[i] == hand.bones[i + 1], role + " hand %d continuous thumb chain %d" % [side, i])
						check(is_equal_approx(shape.endRadius, hand.shapes[i + 1].radius), role + " hand %d continuous thumb radius %d" % [side, i])
		lab.pose(1.0 / 60.0)
		for i in d.arm_shapes.size():
			check(d.arm_poses[i].origin.is_finite(), role + " finite driver pose " + str(i))
		lab.toggle_chest_debug()
		check(lab.chest_debug.solids.get_child_count() >= d.garment_shapes.size(), role + " debug solid count")
		lab.toggle_chest_debug()
		lab.toggle_arm_fold()
		for _frame in 150:
			lab.pose(1.0 / 60.0)
		for side in 2:
			var hand = d._hands[side]
			var palm: Dictionary = hand.shapes[0]
			var thumb: Dictionary = hand.shapes[1]
			var palm_pose: Transform3D = d.arm_poses[palm.source]
			var thumb_pose: Transform3D = d.arm_poses[thumb.source]
			var thumb_base: Vector3 = thumb_pose * Vector3(0, -float(thumb.height) * 0.5, 0)
			var local_base: Vector3 = palm_pose.affine_inverse() * thumb_base
			var half: Vector3 = palm.halfExtents
			var outside := Vector3(maxf(absf(local_base.x) - half.x, 0.0), maxf(absf(local_base.y) - half.y, 0.0), maxf(absf(local_base.z) - half.z, 0.0))
			check(outside.length() <= thumb.radius, role + " hand %d thumb base overlaps palm during arm fold" % side)
		lab.toggle_arm_fold()
	print("FAIL hand shapes" if failed else "PASS hand shapes")
	quit(1 if failed else 0)
