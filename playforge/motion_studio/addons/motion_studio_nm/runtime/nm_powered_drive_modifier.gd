extends RefCounted

# Optional NM.PoweredDrive v1 runtime modifier adapter for MotionModifierStack (nm_modifier_stack.gd).
# Drives ragdoll rigid bodies toward target poses with per-bone stiffness gain, sqrt(a_i) critical
# damping scaling, gravity compensation, and CoM/BoS balance error reporting.

var root_bone := "Pelvis"
var stiffness := 24.0
var damping := 3.0
var max_torque := 40.0
var gravity_comp := 1.0
var active := false
var tick_count := 0
var last_driven_count := 0
var last_balance_error := Vector3.ZERO

func setup(entry: Dictionary, _ctx: Dictionary) -> String:
	var params: Dictionary = entry.get("parameters", {})
	root_bone = str(entry.get("root_bone", "Pelvis"))
	stiffness = float(params.get("stiffness", 24.0))
	damping = float(params.get("damping", 3.0))
	max_torque = float(params.get("maxTorque", 40.0))
	gravity_comp = clampf(float(params.get("gravityComp", 1.0)), 0.0, 1.0)
	active = false
	tick_count = 0
	last_driven_count = 0
	last_balance_error = Vector3.ZERO
	return ""

func reset() -> void:
	active = false
	tick_count = 0
	last_driven_count = 0
	last_balance_error = Vector3.ZERO

func before_physics(weight: float, dt: float, ctx: Dictionary) -> void:
	if weight <= 0.0:
		active = false
		last_driven_count = 0
		return
	var rig = ctx.get("rig", null)
	var actor = ctx.get("actor", null)
	if rig == null or not is_instance_valid(actor) or not (actor is Node3D) or rig.bodies.is_empty():
		active = false
		last_driven_count = 0
		return
	rig.max_drive_torque = max_torque
	var targets: Dictionary = rig.capture_rest_target_poses((actor as Node3D).global_transform)
	last_driven_count = rig.apply_powered_drive(dt, targets, weight, gravity_comp > 0.5)
	last_balance_error = rig.compute_com_and_balance_error()
	active = last_driven_count > 0
	if active:
		tick_count += 1
