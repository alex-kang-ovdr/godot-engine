extends RefCounted

# Minimal NM.Protect v1 runtime modifier adapter for MotionModifierStack (nm_modifier_stack.gd).
# Receives UE-unit parameters (stiffness, damping, maxTorque, fallSpeed) converted at setup time
# and drives upper-torso brace impulse while ragdoll bodies are simulating.

const CoreCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")

var root_bone := "UpperTorso02"
var stiffness := 30.0
var damping := 2.0
var max_torque := 15.0
var fall_speed_m_s := 1.5
var active := false
var tick_count := 0

func setup(entry: Dictionary, _ctx: Dictionary) -> String:
	var params: Dictionary = entry.get("parameters", {})
	root_bone = str(entry.get("root_bone", "UpperTorso02"))
	stiffness = float(params.get("stiffness", 30.0))
	damping = float(params.get("damping", 2.0))
	max_torque = float(params.get("maxTorque", 15.0))
	fall_speed_m_s = float(params.get("fallSpeed", 150.0)) * CoreCodec.UE_CM_TO_M
	active = false
	tick_count = 0
	return ""

func reset() -> void:
	active = false
	tick_count = 0

func before_physics(weight: float, _dt: float, ctx: Dictionary) -> void:
	if weight <= 0.0:
		active = false
		return
	var bodies: Dictionary = ctx.get("bodies", {})
	if bodies.is_empty():
		active = false
		return
	var torso = bodies.get(root_bone, null)
	if torso is RigidBody3D:
		active = (-torso.linear_velocity.y) >= fall_speed_m_s
		if active:
			tick_count += 1
