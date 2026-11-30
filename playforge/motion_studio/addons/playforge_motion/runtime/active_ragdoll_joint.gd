@tool
extends Node3D
## Active ragdoll single-joint PD controller using public Godot Physics APIs.
## Drives a RigidBody3D limb attached to a StaticBody3D anchor via Generic6DOFJoint3D
## with PD torque control, strict torque clamping, physics-document parameter binding,
## and clean teleport reset.

var anchor: StaticBody3D
var limb: RigidBody3D
var joint: Generic6DOFJoint3D

var target_angle_rad: float = 0.0
var kp: float = 18.0
var kd: float = 3.2
var max_torque: float = 20.0
var limit_deg: float = 120.0
var balance_enabled: bool = true
var last_applied_torque: float = 0.0


func build_rig() -> void:
	anchor = StaticBody3D.new()
	anchor.name = "Anchor"
	add_child(anchor)

	limb = RigidBody3D.new()
	limb.name = "Limb"
	limb.mass = 1.0
	limb.gravity_scale = 0.0
	limb.linear_damp = 0.0
	limb.angular_damp = 0.0
	limb.position = Vector3(0.0, -0.5, 0.0)
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.15, 1.0, 0.15)
	col.shape = shape
	limb.add_child(col)
	add_child(limb)

	joint = Generic6DOFJoint3D.new()
	joint.name = "Joint"
	joint.position = Vector3.ZERO
	add_child(joint)
	joint.node_a = joint.get_path_to(anchor)
	joint.node_b = joint.get_path_to(limb)
	joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
	joint.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
	joint.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
	joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, 0.0)
	joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, 0.0)
	joint.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, 0.0)
	joint.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, 0.0)
	joint.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, 0.0)
	joint.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, 0.0)

	joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
	joint.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, 0.0)
	joint.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.0)
	joint.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
	joint.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, 0.0)
	joint.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.0)
	joint.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
	_apply_angular_limit()


func configure_from_physics(physics: Dictionary) -> Dictionary:
	var strength := clampf(float(physics.get("strength", 0.65)), 0.0, 1.0)
	limit_deg = clampf(float(physics.get("limit", 45.0)), 1.0, 120.0)
	balance_enabled = bool(physics.get("balance", true))
	kp = lerpf(2.0, 28.0, strength) * (1.0 if balance_enabled else 0.25)
	kd = lerpf(0.6, 4.8, strength)
	max_torque = lerpf(1.0, 24.0, strength)
	_apply_angular_limit()
	return {
		"strength": strength,
		"limit_deg": limit_deg,
		"balance": balance_enabled,
		"kp": kp,
		"kd": kd,
		"max_torque": max_torque,
	}


func _apply_angular_limit() -> void:
	if is_instance_valid(joint):
		var rad := deg_to_rad(limit_deg)
		joint.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -rad)
		joint.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, rad)


func get_joint_angle_z() -> float:
	if not is_instance_valid(limb):
		return 0.0
	var local_q := (global_basis.get_rotation_quaternion().inverse() * limb.global_basis.get_rotation_quaternion()).normalized()
	return local_q.get_euler().z


func step_control() -> float:
	if not is_instance_valid(limb):
		return 0.0
	var angle := get_joint_angle_z()
	var local_omega := global_basis.inverse() * limb.angular_velocity
	var err := wrapf(target_angle_rad - angle, -PI, PI)
	var raw_torque := kp * err - kd * local_omega.z
	last_applied_torque = clampf(raw_torque, -max_torque, max_torque)
	var world_torque := global_basis * Vector3(0.0, 0.0, last_applied_torque)
	limb.apply_torque(world_torque)
	return last_applied_torque


func teleport_reset(new_root_transform: Transform3D, reset_angle_z: float = 0.0) -> void:
	global_transform = new_root_transform
	var rot_z := Basis(Vector3.BACK, reset_angle_z)
	var limb_local := Transform3D(rot_z, rot_z * Vector3(0.0, -0.5, 0.0))
	var limb_world := new_root_transform * limb_local
	if is_instance_valid(limb):
		PhysicsServer3D.body_set_state(limb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, limb_world)
		PhysicsServer3D.body_set_state(limb.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(limb.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		limb.global_transform = limb_world
		limb.linear_velocity = Vector3.ZERO
		limb.angular_velocity = Vector3.ZERO
	target_angle_rad = reset_angle_z
	last_applied_torque = 0.0
