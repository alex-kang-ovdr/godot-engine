extends RefCounted

# Generic NM.ActiveBalance v1 runtime modifier adapter for MotionModifierStack.
# Keeps an articulated PhysicsRig upright while absorbing physical push impulses:
# root upright righting torque, relative joint-space PD motors (Newton's 3rd law pairs),
# procedural stumble stride & arm counterbalance, stance height support spring-damper,
# limb gravity compensation, and horizontal stance braking (foot drag).

var root_bone := "Pelvis"
var stiffness := 58.0
var damping := 6.5
var max_torque := 70.0
var upright_torque := 110.0
var support_stiffness := 760.0
var support_damping := 92.0
var foot_drag := 2.4
var gravity_comp := 0.78

var active := false
var tick_count := 0
var elapsed := 0.0
var last_push_speed := 0.0
var last_balance_error := Vector3.ZERO

func setup(entry: Dictionary, _ctx: Dictionary) -> String:
	var params: Dictionary = entry.get("parameters", {})
	root_bone = str(entry.get("root_bone", "Pelvis"))
	stiffness = float(params.get("stiffness", 58.0))
	damping = float(params.get("damping", 6.5))
	max_torque = float(params.get("maxTorque", 70.0))
	upright_torque = float(params.get("uprightTorque", 110.0))
	support_stiffness = float(params.get("supportStiffness", 760.0))
	support_damping = float(params.get("supportDamping", 92.0))
	foot_drag = float(params.get("footDrag", 2.4))
	gravity_comp = clampf(float(params.get("gravityComp", 0.78)), 0.0, 1.0)
	reset()
	return ""

func reset() -> void:
	active = false
	tick_count = 0
	elapsed = 0.0
	last_push_speed = 0.0
	last_balance_error = Vector3.ZERO

func before_physics(weight: float, dt: float, ctx: Dictionary) -> void:
	if weight <= 0.0:
		active = false
		return
	var rig = ctx.get("rig", null)
	var actor = ctx.get("actor", null)
	if rig == null or not is_instance_valid(actor) or not (actor is Node3D) or rig.bodies.is_empty() or not is_instance_valid(rig.anchor):
		active = false
		return
	var anchor: RigidBody3D = rig.anchor
	var actor3 := actor as Node3D
	elapsed += dt

	# 1. Build parent map from joint definitions.
	var parent_by_child := {}
	for j in rig.source.get("joints", []):
		if j is Dictionary and j.has("child") and j.has("parent"):
			parent_by_child[str(j.child)] = str(j.parent)

	# 2. Ground raycast under pelvis anchor for stance height support.
	var offset: float = float(rig.source.get("offset", 0.95))
	var ray_len: float = offset + 0.55
	var world_3d := actor3.get_world_3d()
	var ghit := {}
	if world_3d != null and world_3d.direct_space_state != null:
		ghit = world_3d.direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(
				anchor.global_position,
				anchor.global_position - Vector3.UP * ray_len,
				1
			)
		)
	var grounded := not ghit.is_empty()
	var pelvis_h: float = (anchor.global_position.y - float(ghit.position.y)) if grounded else offset

	# 3. Capture rest targets & add subtle procedural stumble stride / arm counterbalance.
	var targets: Dictionary = rig.capture_rest_target_poses(actor3.global_transform)
	var v_horiz := Vector2(anchor.linear_velocity.x, anchor.linear_velocity.z)
	var v_mag := v_horiz.length()
	last_push_speed = v_mag
	if v_mag > 0.25:
		var stride_amp := clampf(v_mag / 3.2, 0.0, 1.0)
		var ph := elapsed * 10.5
		var side_axis: Vector3 = actor3.global_basis.x.normalized()
		var fwd_axis: Vector3 = (-actor3.global_basis.z).normalized()
		for bk in targets:
			var bl := str(bk).to_lower()
			var xf: Transform3D = targets[bk]
			if "thigh" in bl:
				var sign_lr := 1.0 if "left" in bl else (-1.0 if "right" in bl else 0.0)
				if sign_lr != 0.0:
					xf.basis = (Basis(side_axis, sign_lr * 0.28 * stride_amp * sin(ph)) * xf.basis).orthonormalized()
					targets[bk] = xf
			elif "calf" in bl or "shin" in bl:
				xf.basis = (Basis(side_axis, -0.22 * stride_amp) * xf.basis).orthonormalized()
				targets[bk] = xf
			elif "upperarm" in bl:
				var arm_sign := 1.0 if "left" in bl else (-1.0 if "right" in bl else 0.0)
				xf.basis = (Basis(fwd_axis, arm_sign * 0.24 * stride_amp) * Basis(side_axis, 0.30 * stride_amp) * xf.basis).orthonormalized()
				targets[bk] = xf

	# 4. Root upright righting torque on pelvis anchor (unconditionally active while weighted).
	if targets.has(rig.source.anchor):
		var tgt_root: Transform3D = targets[rig.source.anchor]
		var q_root: Quaternion = (tgt_root.basis.orthonormalized() * anchor.global_basis.orthonormalized().inverse()).orthonormalized().get_rotation_quaternion()
		if q_root.w < 0.0:
			q_root = Quaternion(-q_root.x, -q_root.y, -q_root.z, -q_root.w)
		var ang_r := q_root.get_angle()
		var tau_r := Vector3.ZERO
		if ang_r > 0.0005:
			tau_r += q_root.get_axis() * ang_r * (upright_torque * weight)
		tau_r -= anchor.angular_velocity * (damping * 1.45 * sqrt(maxf(0.05, weight)))
		var max_root_tau := max_torque * 2.0 * weight
		if tau_r.length() > max_root_tau:
			tau_r = tau_r.normalized() * max_root_tau
		anchor.apply_torque(tau_r)

	# 5. Relative joint-space PD torques with Newton's 3rd law action-reaction pairs.
	var total_mass := 0.0
	var upper_torso: RigidBody3D = null
	for cand in ["Ribcage", "Spine2", "Chest_M", "UpperTorso02", "Spine"]:
		if rig.bodies.has(cand) and is_instance_valid(rig.bodies[cand]) and rig.bodies[cand] != anchor:
			upper_torso = rig.bodies[cand]
			break

	for bk in rig.bodies:
		var body = rig.bodies[bk]
		if not (body is RigidBody3D) or not is_instance_valid(body):
			continue
		total_mass += body.mass
		if body.angular_velocity.length() > 14.0:
			body.angular_velocity = body.angular_velocity.limit_length(14.0)
		var bl := str(bk).to_lower()
		# Limb gravity compensation on non-foot, non-anchor bodies.
		if grounded and body != anchor and not ("foot" in bl or "ankle" in bl):
			body.apply_central_force(Vector3.UP * (body.mass * 9.8 * 0.42 * gravity_comp * weight))
		if not targets.has(bk):
			continue
		var pname: String = str(parent_by_child.get(bk, ""))
		if pname == "" or not rig.bodies.has(pname) or not targets.has(pname):
			continue
		var pbody: RigidBody3D = rig.bodies[pname]
		if not is_instance_valid(pbody):
			continue
		var tgt: Transform3D = targets[bk]
		var rel_target: Basis = ((targets[pname] as Transform3D).basis.orthonormalized().inverse() * tgt.basis.orthonormalized()).orthonormalized()
		var desired_b: Basis = (pbody.global_basis.orthonormalized() * rel_target).orthonormalized()
		var q_err: Quaternion = (desired_b * body.global_basis.orthonormalized().inverse()).orthonormalized().get_rotation_quaternion()
		if q_err.w < 0.0:
			q_err = Quaternion(-q_err.x, -q_err.y, -q_err.z, -q_err.w)
		var angle := q_err.get_angle()
		var is_spine: bool = ("spine" in bl or "ribcage" in bl or "chest" in bl or "torso" in bl)
		var ks_eff: float = (stiffness * 0.55 if is_spine else stiffness) * weight
		var kd_eff: float = damping * sqrt(maxf(0.05, weight))
		var rel_omega: Vector3 = body.angular_velocity - pbody.angular_velocity
		var tau := Vector3.ZERO
		if angle > 0.0005:
			tau += q_err.get_axis() * angle * ks_eff
		tau -= rel_omega * kd_eff
		var max_tau := max_torque * weight
		if tau.length() > max_tau:
			tau = tau.normalized() * max_tau
		body.apply_torque(tau)
		pbody.apply_torque(-tau * 0.65)

	# 6. Vertical stance height-support spring-damper so character stays upright on feet.
	if grounded and pelvis_h > 0.42 and total_mass > 0.1:
		var desired_h := offset * 0.96
		var f_up := (
			total_mass * 9.8 * 0.58
			+ (desired_h - pelvis_h) * support_stiffness
			- anchor.linear_velocity.y * support_damping
		)
		f_up = clampf(f_up, -250.0, total_mass * 24.0) * weight
		if is_instance_valid(upper_torso):
			anchor.apply_central_force(Vector3.UP * (f_up * 0.65))
			upper_torso.apply_central_force(Vector3.UP * (f_up * 0.35))
		else:
			anchor.apply_central_force(Vector3.UP * f_up)

	# 7. Horizontal stance braking (foot drag) on pelvis anchor and upper torso.
	if foot_drag > 0.0:
		var drag_a := Vector3(-anchor.linear_velocity.x, 0.0, -anchor.linear_velocity.z) * (anchor.mass * foot_drag * weight)
		anchor.apply_central_force(drag_a)
		if is_instance_valid(upper_torso):
			var drag_t := Vector3(-upper_torso.linear_velocity.x, 0.0, -upper_torso.linear_velocity.z) * (upper_torso.mass * foot_drag * weight)
			upper_torso.apply_central_force(drag_t)

	# 8. Report CoM / BoS balance error.
	last_balance_error = rig.compute_com_and_balance_error()
	active = true
	tick_count += 1
