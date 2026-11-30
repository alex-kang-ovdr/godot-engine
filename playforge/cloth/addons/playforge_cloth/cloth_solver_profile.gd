@tool
class_name ClothSolverProfile
extends Resource

## Reusable fabric physics & motion-transfer profile shared by StaticMesh and SkeletalMesh cloth.

enum TeleportMode {
	RESET = 0,
	KEEP = 1,
}

@export var preset_name: String = "Cotton"

@export_group("Solver")
@export_range(1, 8) var substeps: int = 2
@export_range(1, 16) var iterations: int = 5
@export var gravity: float = 9.8
@export var gravity_dir: Vector3 = Vector3(0.0, -1.0, 0.0)
@export_range(0.0, 20.0) var damping: float = 3.0
@export_range(0.001, 0.15) var particle_radius: float = 0.015
@export var max_fixup_dt: float = 0.033333

@export_group("Constraints")
@export_range(0.0, 1.0) var stretch_stiffness: float = 0.98
@export_range(0.0, 1.0) var bend_stiffness: float = 0.55
@export_range(0.0, 1.0) var pose_stiffness: float = 0.04
@export_range(1.0, 1.5) var lra_max_ratio: float = 1.03
@export var use_geodesic_lra: bool = true

@export_group("Limits & Collision")
@export var enable_backstop: bool = true
@export var backstop_distance: float = 0.015
@export var backstop_radius: float = 0.35
@export var max_distance: float = 0.0
@export var min_normal_distance: float = -1.0
@export var max_normal_distance: float = -1.0
@export var edge_collision: bool = true
@export_range(0.0, 1.0) var contact_friction: float = 0.25

@export_group("Stitch (Double-Layer / Seam)")
@export var stitch_overlap_distance: float = 0.0
@export var stitch_allowed_distance: float = 0.008
@export_range(0.0, 1.0) var stitch_stiffness: float = 0.85

@export_group("Motion Transfer & Teleport")
@export_range(0.0, 1.0) var world_inertia: float = 0.85
@export var max_move_speed: float = 12.0
@export var max_rot_speed_deg: float = 720.0
@export var use_transfer_motion_ramp: bool = true
@export var min_trans_speed: float = 1.0
@export var max_trans_speed: float = 12.0
@export_range(0.0, 1.0) var min_trans_blend: float = 0.0
@export_range(0.0, 1.0) var max_trans_blend: float = 0.85
@export var min_rot_speed_deg: float = 45.0
@export var max_rot_speed_deg_ramp: float = 540.0
@export_range(0.0, 1.0) var min_rot_blend: float = 0.0
@export_range(0.0, 1.0) var max_rot_blend: float = 0.85
@export var teleport_distance: float = 1.5
@export var teleport_angle_deg: float = 75.0
@export var teleport_mode: TeleportMode = TeleportMode.RESET
@export var cull_distance: float = 35.0


static func create_preset(p_name: String) -> ClothSolverProfile:
	var p := ClothSolverProfile.new()
	p.preset_name = p_name
	match p_name:
		"Silk":
			p.damping = 1.8
			p.stretch_stiffness = 0.96
			p.bend_stiffness = 0.12
			p.pose_stiffness = 0.01
			p.contact_friction = 0.12
		"Cotton":
			p.damping = 3.0
			p.stretch_stiffness = 0.98
			p.bend_stiffness = 0.45
			p.pose_stiffness = 0.03
			p.contact_friction = 0.30
		"Leather":
			p.damping = 5.0
			p.stretch_stiffness = 0.99
			p.bend_stiffness = 0.88
			p.pose_stiffness = 0.10
			p.contact_friction = 0.55
		"HeavyCape":
			p.damping = 3.5
			p.stretch_stiffness = 0.99
			p.bend_stiffness = 0.65
			p.pose_stiffness = 0.03
			p.contact_friction = 0.35
			p.enable_backstop = true
		"Flag":
			p.damping = 1.4
			p.stretch_stiffness = 0.98
			p.bend_stiffness = 0.20
			p.pose_stiffness = 0.0
			p.enable_backstop = false
			p.contact_friction = 0.15
		"Curtain":
			p.damping = 2.6
			p.stretch_stiffness = 0.98
			p.bend_stiffness = 0.38
			p.pose_stiffness = 0.0
			p.enable_backstop = false
			p.contact_friction = 0.45
	return p


func to_config_dict() -> Dictionary:
	return {
		"substeps": substeps,
		"iterations": iterations,
		"gravity": gravity,
		"gravity_dir": gravity_dir,
		"damping": damping,
		"particle_radius": particle_radius,
		"max_fixup_dt": max_fixup_dt,
		"stretch_stiffness": stretch_stiffness,
		"bend_stiffness": bend_stiffness,
		"pose_stiffness": pose_stiffness,
		"lra_max_ratio": lra_max_ratio,
		"use_geodesic_lra": use_geodesic_lra,
		"enable_backstop": enable_backstop,
		"backstop_distance": backstop_distance,
		"backstop_radius": backstop_radius,
		"max_distance": max_distance,
		"min_normal_distance": min_normal_distance,
		"max_normal_distance": max_normal_distance,
		"edge_collision": edge_collision,
		"contact_friction": contact_friction,
		"stitch_overlap_distance": stitch_overlap_distance,
		"stitch_allowed_distance": stitch_allowed_distance,
		"stitch_stiffness": stitch_stiffness,
		"world_inertia": world_inertia,
		"max_move_speed": max_move_speed,
		"max_rot_speed_deg": max_rot_speed_deg,
		"use_transfer_motion_ramp": use_transfer_motion_ramp,
		"min_trans_speed": min_trans_speed,
		"max_trans_speed": max_trans_speed,
		"min_trans_blend": min_trans_blend,
		"max_trans_blend": max_trans_blend,
		"min_rot_speed_deg": min_rot_speed_deg,
		"max_rot_speed_deg_ramp": max_rot_speed_deg_ramp,
		"min_rot_blend": min_rot_blend,
		"max_rot_blend": max_rot_blend,
		"teleport_distance": teleport_distance,
		"teleport_angle_deg": teleport_angle_deg,
		"teleport_mode": int(teleport_mode),
		"cull_distance": cull_distance,
	}
