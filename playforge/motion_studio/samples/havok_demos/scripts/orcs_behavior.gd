@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript behavior controller for Havok ToolAssets Orcs
# (Captain: Twist + Sense/Attach Axe + Powered/RB Ragdoll;
#  Grunt: Delayed/Timer/Expression Stagger + PoseMatching Getup;
#  Troll: LookAt + CameraShake + Particle + Int Payloads + Ragdoll).

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "Orcs: onActivate(%s)" % state_id)

func on_captain_weapon_sense(actor, state_id: String, _dt: float) -> void:
	var has_wep := bool(get_var(actor, "HasWeapon", true))
	set_var(actor, "TwistAngle", clampf(float(get_var(actor, "TwistAngle", 0.0)), -45.0, 45.0))
	if not has_wep:
		set_var(actor, "WeaponSensed", true)
	if is_instance_valid(actor) and int(actor.tick) % 60 == 0:
		log_script(actor, "Orc Captain: sensor check (%s)" % state_id)

func on_grunt_stagger_update(actor, _state_id: String, dt: float) -> void:
	var timer_v := float(get_var(actor, "StaggerTimer", 0.0)) + dt
	set_var(actor, "StaggerTimer", timer_v)
	var hp := float(get_var(actor, "Health", 100.0))
	set_var(actor, "LowHealth", hp < 30.0)

func on_grunt_getup_activate(actor, state_id: String) -> void:
	set_var(actor, "StaggerTimer", 0.0)
	set_var(actor, "IsRagdoll", false)
	log_script(actor, "Orc Grunt: PoseMatching getup from %s" % state_id)

func on_troll_slam_activate(actor, state_id: String) -> void:
	set_var(actor, "SlamCount", int(get_var(actor, "SlamCount", 0)) + 1)
	if is_instance_valid(actor) and actor.has_method("raise_live_event"):
		log_script(actor, "Orc Troll: Slam payload in %s" % state_id)

func on_activate_ragdoll(actor, state_id: String) -> void:
	set_var(actor, "IsRagdoll", true)
	log_script(actor, "Orc: Ragdoll engaged (%s)" % state_id)
