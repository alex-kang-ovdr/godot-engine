extends SceneTree

const KawaiiCodec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const KawaiiMod := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")

func _initialize() -> void:
	run.call_deferred()

func _check(condition: bool, message: String) -> bool:
	if condition:
		return true
	printerr("FAIL: ", message)
	quit(1)
	return false

func _make_chain(bone_count: int = 4, segment_length: float = 0.15) -> Skeleton3D:
	var skeleton := Skeleton3D.new()
	skeleton.name = "KawaiiPhysicsTestSkeleton"
	skeleton.add_bone("BodyCore")
	skeleton.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)))
	var parent := 0
	for i in bone_count:
		var index := skeleton.get_bone_count()
		skeleton.add_bone("KP_Chain_%02d" % i)
		skeleton.set_bone_parent(index, parent)
		var offset := Vector3(0.10, 0.0, 0.0) if i == 0 else Vector3(segment_length, 0.0, 0.0)
		skeleton.set_bone_rest(index, Transform3D(Basis.IDENTITY, offset))
		parent = index
	skeleton.reset_bone_poses()
	return skeleton

func _spec(overrides: Dictionary = {}) -> Dictionary:
	var value := {
		"id": "physics_regression", "name": "PhysicsRegression", "enabled": true,
		"alpha": 1.0, "root_bone": "KP_Chain_00",
		"additional_root_bones": [] as Array[String], "exclude_bones": [] as Array[String],
		"dummy_bone_length": 0.10, "bone_subdivision_count": 0,
		"damping": 0.10, "stiffness": 0.05,
		"world_damping_location": 0.80, "world_damping_rotation": 0.80,
		"radius": 0.03, "limit_angle": 0.0,
		"gravity": Vector3(0.0, -9.8, 0.0), "simple_external_force": Vector3.ZERO,
		"wind_scale": 1.0, "target_framerate": 60, "time_scale": 1.0,
		"warm_up_frames": 0, "reset_after_teleport": true,
		"limits": [] as Array[Dictionary],
	}
	for key in overrides:
		value[key] = overrides[key]
	return value

func _simulate(skeleton: Skeleton3D, modifier: Node, frames: int, dt: float = 1.0 / 60.0) -> void:
	for _frame in frames:
		skeleton.reset_bone_poses()
		skeleton.force_update_all_bone_transforms()
		modifier.step_simulation(dt)

func run() -> void:
	# UE centimetres and Z-up map to Godot metres and Y-up; round-trip preserves input.
	var gravity := KawaiiCodec.ue_vec_cm_to_godot_m({"x": 0.0, "y": 0.0, "z": -980.0})
	if not _check(gravity.is_equal_approx(Vector3(0.0, -9.8, 0.0)), "UE gravity conversion mismatch: %s" % gravity): return
	var converted := KawaiiCodec.ue_vec_cm_to_godot_m({"x": 100.0, "y": 50.0, "z": 25.0})
	if not _check(converted.is_equal_approx(Vector3(1.0, 0.25, -0.5)), "UE vector conversion mismatch: %s" % converted): return
	var round_trip: Dictionary = KawaiiCodec.godot_m_to_ue_vec_cm(converted)
	if not _check(absf(float(round_trip.x) - 100.0) < 0.01 and absf(float(round_trip.y) - 50.0) < 0.01 and absf(float(round_trip.z) - 25.0) < 0.01, "Vector conversion round-trip mismatch"): return

	var host := Node3D.new()
	root.add_child(host)
	var skeleton := _make_chain()
	host.add_child(skeleton)
	var modifier := KawaiiMod.new()
	skeleton.add_child(modifier)
	modifier.set_modifiers([_spec()])
	if not _check(modifier.get_chain_count() == 1 and modifier.get_total_simulated_bones() == 4, "Chain discovery/count mismatch"): return

	# Gravity moves the chain while each simulated segment retains its rest length.
	var rest_tip := skeleton.get_bone_global_rest(4).origin
	var rest_leaf_rotation := skeleton.get_bone_global_rest(4).basis.get_rotation_quaternion()
	# UE fixed-substep output interpolation returns PrevStepPoseOffset (1 step behind at 60 Hz), so frame 46 matches 45 simulated steps.
	_simulate(skeleton, modifier, 46)
	var simulated_tip := skeleton.get_bone_global_pose(4).origin
	if not _check(simulated_tip.y < rest_tip.y - 0.08, "Gravity did not droop chain: rest %.4f sim %.4f" % [rest_tip.y, simulated_tip.y]): return
	if not _check(rest_leaf_rotation.angle_to(skeleton.get_bone_global_pose(4).basis.get_rotation_quaternion()) > 0.05, "Dummy leaf rotation did not follow chain"): return
	for index in range(2, 5):
		var length := skeleton.get_bone_global_pose(index).origin.distance_to(skeleton.get_bone_global_pose(index - 1).origin)
		if not _check(absf(length - 0.15) < 0.002, "Segment length drift at bone %d: %.5f" % [index, length]): return

	# Cone limit keeps a strongly pulled segment within the configured angle.
	modifier.set_modifiers([_spec({"limit_angle": 25.0, "stiffness": 0.0, "gravity": Vector3(0.0, -30.0, 0.0)})])
	_simulate(skeleton, modifier, 60)
	var direction := (skeleton.get_bone_global_pose(2).origin - skeleton.get_bone_global_pose(1).origin).normalized()
	var angle := rad_to_deg(acos(clampf(direction.dot(Vector3.RIGHT), -1.0, 1.0)))
	if not _check(angle <= 25.5 and angle > 10.0, "Cone angle clamp failed: %.2f degrees" % angle): return

	# Sphere outer constraint excludes the simulated bone from collider volume.
	var sphere_offset := Vector3(0.25, -0.08, 0.0)
	modifier.set_modifiers([_spec({"stiffness": 0.0, "limits": [{
		"type": "Sphere", "driving_bone": "BodyCore", "radius": 0.12,
		"offset_location": sphere_offset, "offset_rotation": Quaternion.IDENTITY,
		"limit_type": "Outer", "enabled": true,
	}]})])
	_simulate(skeleton, modifier, 45)
	var sphere_distance := skeleton.get_bone_global_pose(2).origin.distance_to(Vector3(0.0, 1.0, 0.0) + sphere_offset)
	if not _check(sphere_distance >= 0.12 + 0.03 - 0.01, "Sphere outer constraint violated: %.4f" % sphere_distance): return

	# Capsule constraint is measured against its closest point on the Y axis.
	modifier.set_modifiers([_spec({"stiffness": 0.0, "limits": [{
		"type": "Capsule", "driving_bone": "BodyCore", "radius": 0.10, "length": 0.30,
		"offset_location": Vector3(0.25, -0.10, 0.0), "offset_rotation": Quaternion.IDENTITY, "enabled": true,
	}]})])
	_simulate(skeleton, modifier, 40)
	var capsule_pos := skeleton.get_bone_global_pose(2).origin
	var capsule_center := Vector3(0.25, 0.90, 0.0)
	var capsule_closest := Vector3(capsule_center.x, clampf(capsule_pos.y, capsule_center.y - 0.15, capsule_center.y + 0.15), capsule_center.z)
	if not _check(capsule_pos.distance_to(capsule_closest) >= 0.10 + 0.03 - 0.015, "Capsule constraint violated"): return

	# Oriented box and plane each act as a floor under the chain.
	modifier.set_modifiers([_spec({"stiffness": 0.0, "limits": [{
		"type": "Box", "driving_bone": "BodyCore", "extent": Vector3(1.0, 0.05, 1.0),
		"offset_location": Vector3(0.25, -0.12, 0.0), "offset_rotation": Quaternion.IDENTITY, "enabled": true,
	}]})])
	_simulate(skeleton, modifier, 40)
	if not _check(skeleton.get_bone_global_pose(3).origin.y >= 0.93 + 0.03 - 0.02, "Box floor constraint violated"): return
	modifier.set_modifiers([_spec({"stiffness": 0.0, "limits": [{
		"type": "Planar", "driving_bone": "BodyCore", "offset_location": Vector3(0.0, -0.05, 0.0),
		"offset_rotation": Quaternion.IDENTITY, "enabled": true,
	}]})])
	_simulate(skeleton, modifier, 45)
	if not _check(skeleton.get_bone_global_pose(4).origin.y >= 0.95 + 0.03 - 0.01, "Planar floor constraint violated"): return

	# Teleport resets accumulated state; alpha zero leaves the incoming animation pose intact.
	modifier.set_modifiers([_spec({"gravity": Vector3.ZERO, "world_damping_location": 0.0, "reset_after_teleport": true})])
	skeleton.global_position = Vector3.ZERO
	skeleton.reset_bone_poses()
	skeleton.force_update_all_bone_transforms()
	modifier.step_simulation(1.0 / 60.0)
	skeleton.global_position = Vector3(10.0, 0.0, 0.0)
	skeleton.reset_bone_poses()
	skeleton.force_update_all_bone_transforms()
	modifier.step_simulation(1.0 / 60.0)
	var teleport_delta := skeleton.get_bone_global_pose(4).origin.distance_to(skeleton.get_bone_global_rest(4).origin)
	if not _check(teleport_delta < 0.01, "Teleport reset failed: delta %.4f" % teleport_delta): return
	modifier.set_modifiers([_spec({"alpha": 0.0, "gravity": Vector3(0.0, -20.0, 0.0)})])
	_simulate(skeleton, modifier, 15)
	if not _check(skeleton.get_bone_global_pose(4).origin.is_equal_approx(skeleton.get_bone_global_rest(4).origin), "Alpha zero changed animated pose"): return

	# Two subdivisions must interpolate the live segment, including non-vertical strands.
	skeleton.reset_bone_poses()
	modifier.set_modifiers([_spec({"bone_subdivision_count": 2, "gravity": Vector3.ZERO})])
	_simulate(skeleton, modifier, 1)
	var nodes: Array = modifier._chains[0].bones
	for i in 3:
		var expected := Vector3(0.1 + 0.05 * i, 1.0, 0.0)
		if not _check(expected.is_equal_approx(nodes[i].location), "Subdivision drift at %d" % i): return

	# Warmup is applied once, and repeated only on reset. A state change must not leak history.
	skeleton.reset_bone_poses()
	modifier.set_modifiers([_spec({"warm_up_frames": 8, "states": ["Run"]})])
	modifier.set_modifier_state("Idle")
	_simulate(skeleton, modifier, 1)
	if not _check(skeleton.get_bone_global_pose(4).origin.is_equal_approx(rest_tip), "Inactive state moved tip"): return
	modifier.set_modifier_state("Run")
	_simulate(skeleton, modifier, 1)
	var warm_tip := skeleton.get_bone_global_pose(4).origin
	_simulate(skeleton, modifier, 1)
	var second := skeleton.get_bone_global_pose(4).origin
	modifier.reset_dynamics()
	_simulate(skeleton, modifier, 1)
	if not _check(skeleton.get_bone_global_pose(4).origin.is_equal_approx(warm_tip), "Reset retained dynamics"): return
	modifier.set_modifiers([_spec()])
	_simulate(skeleton, modifier, 9)
	if not _check(skeleton.get_bone_global_pose(4).origin.is_equal_approx(warm_tip), "Warmup frame count"): return
	_simulate(skeleton, modifier, 1)
	if not _check(skeleton.get_bone_global_pose(4).origin.is_equal_approx(second), "Warmup ran twice"): return
	# A zero-length helper inside a sphere must not be separated from its parent.
	skeleton.set_bone_rest(2, Transform3D.IDENTITY)
	skeleton.reset_bone_poses()
	modifier.set_modifiers([_spec({"limits": [{"type": "Sphere", "driving_bone": "BodyCore", "radius": 0.25}]})])
	_simulate(skeleton, modifier, 15)
	if not _check(skeleton.get_bone_global_pose(2).origin.is_equal_approx(skeleton.get_bone_global_pose(1).origin),
			"Collision separated a coincident joint"): return
	host.queue_free()
	print("PASS: Kawaii physics conversion, gravity, lengths, dummy leaf, angle, sphere/capsule/box/plane, teleport and alpha")
	quit(0)
