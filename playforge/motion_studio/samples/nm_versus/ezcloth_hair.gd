extends RefCounted

# motion_studio_ezcloth 네이티브 Phase P / LayeredSpring 래퍼.
const NativeCloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

# EzCloth (btCloth::Spring architecture) uniform 2-column quad-card simMesh -> Skeleton3D bone solver.
# Every hair chain (Eve front bangs, side hair, ponytail, and Tachy hair) is built as a uniform
# 2-column rectangular quad strip (cols >= 2) with rung-width + diagonal shear links, parallel-
# transported rest frames, and 3-axis orthonormal swing+twist bone reconstruction.
# Front bangs (Zone.FRONT_BANG) and side hair (Zone.SIDE_HAIR) are strictly isolated with
# independent grain-aligned vertex alpha stiffness (COLOR_0.a) and skyward billowing lift.

enum Zone { FRONT_BANG = 0, SIDE_HAIR = 1, PONYTAIL = 2, TACHY_HAIR = 3, ARM_WING = 4, NECKTIE = 5, FRONT_FLAP = 6 }

const ZONE_COUNT := 7
const ALL_ZONES := [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR, Zone.ARM_WING, Zone.NECKTIE, Zone.FRONT_FLAP]

const PART_NAMES := {
	Zone.FRONT_BANG: "front_bang",
	Zone.SIDE_HAIR: "side_hair",
	Zone.PONYTAIL: "ponytail",
	Zone.TACHY_HAIR: "tachy_hair",
	Zone.ARM_WING: "arm_wing",
	Zone.NECKTIE: "necktie",
	Zone.FRONT_FLAP: "front_flap",
}
const NAME_TO_ZONE := {
	"front_bang": Zone.FRONT_BANG,
	"side_hair": Zone.SIDE_HAIR,
	"ponytail": Zone.PONYTAIL,
	"tachy_hair": Zone.TACHY_HAIR,
	"arm_wing": Zone.ARM_WING,
	"necktie": Zone.NECKTIE,
	"front_flap": Zone.FRONT_FLAP,
}
const TAIL_GAINS := [0.86, 1.04, 1.08, 1.14, 1.10, 1.24, 1.18, 0.96, 1.02, 1.20, 0.92, 1.12, 1.06, 1.16, 0.98]
const DEFAULT_ALPHA_CURVES := {
	Zone.FRONT_BANG: {"fixed_end": 0.08, "free_start": 0.90, "mid_x": 0.48, "mid_y": 0.50, "free_floor": 0.12},
	Zone.SIDE_HAIR:  {"fixed_end": 0.20, "free_start": 0.85, "mid_x": 0.52, "mid_y": 0.48, "free_floor": 0.14},
	Zone.PONYTAIL:   {"fixed_end": 0.10, "free_start": 0.58, "mid_x": 0.32, "mid_y": 0.42, "free_floor": 0.05},
	Zone.TACHY_HAIR: {"fixed_end": 0.10, "free_start": 0.68, "mid_x": 0.38, "mid_y": 0.46, "free_floor": 0.08},
	Zone.ARM_WING:   {"fixed_end": 0.08, "free_start": 0.52, "mid_x": 0.28, "mid_y": 0.42, "free_floor": 0.06},
	Zone.NECKTIE:    {"fixed_end": 0.06, "free_start": 0.56, "mid_x": 0.28, "mid_y": 0.44, "free_floor": 0.08},
	Zone.FRONT_FLAP: {"fixed_end": 0.14, "free_start": 0.72, "mid_x": 0.42, "mid_y": 0.54, "free_floor": 0.18},
}
const DEFAULT_NORMAL_RANGES := {
	Zone.FRONT_BANG: {"use_min_normal_dist": false, "min_normal_dist": -0.04, "use_max_normal_dist": false, "max_normal_dist": 0.24, "normal_stiffness": 1.00},
	Zone.SIDE_HAIR:  {"use_min_normal_dist": true,  "min_normal_dist":  0.00, "use_max_normal_dist": true,  "max_normal_dist": 0.04, "normal_stiffness": 1.00},
	Zone.PONYTAIL:   {"use_min_normal_dist": false, "min_normal_dist": -0.10, "use_max_normal_dist": false, "max_normal_dist": 0.35, "normal_stiffness": 0.85},
	Zone.TACHY_HAIR: {"use_min_normal_dist": false, "min_normal_dist": -0.02, "use_max_normal_dist": false, "max_normal_dist": 0.24, "normal_stiffness": 0.90},
	Zone.ARM_WING:   {"use_min_normal_dist": false, "min_normal_dist": -0.06, "use_max_normal_dist": false, "max_normal_dist": 0.45, "normal_stiffness": 0.80},
	Zone.NECKTIE:    {"use_min_normal_dist": false, "min_normal_dist": -0.02, "use_max_normal_dist": false, "max_normal_dist": 0.24, "normal_stiffness": 0.85},
	Zone.FRONT_FLAP: {"use_min_normal_dist": true,  "min_normal_dist":  0.00, "use_max_normal_dist": true,  "max_normal_dist": 0.045, "normal_stiffness": 0.90},
}

static func _is_rig_space_zone(z: int) -> bool:
	return z == Zone.ARM_WING or z == Zone.NECKTIE or z == Zone.FRONT_FLAP
const SPRING_CURVE_KEYS := ["standard_curve", "stretch_curve", "bend_curve", "stitch_curve", "local_range_curve"]
const DEFAULT_SPRING_CURVE := {"root_y": 1.0, "mid_x": 0.5, "mid_y": 1.0, "tip_y": 1.0}
const PART_PHYS_KEYS := [
	"enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range",
	"stiffness", "lateral_stiffness", "shear_stiffness", "stretch_limit", "compression_limit", "standard_use_substep",
	"bend_stiffness", "bend_curvature", "bend_flatness", "bend_max_angle_deg", "bend_use_substep",
	"stretch_stiffness", "allowed_stretch", "stretch_rigid_factor", "stretch_use_substep",
	"stitch_stiffness", "allowed_stitch_distance", "stitch_use_substep",
	"damping", "local_range_scale", "local_range_max_cm", "local_range_stiffness",
	"particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "radius_scale",
	"gravity_scale", "wind_scale",
	"pin_mode", "fixed_vertex_alpha", "top_pin_band", "particle_mass", "double_sided",
	"dummy_bone_length", "limit_angle", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep",
	"teleport_velocity", "reset_after_teleport", "target_framerate", "slow_motion_factor",
	"use_blend_translation", "min_translation_blend", "max_translation_blend", "simulation_method",
	"use_min_normal_dist", "min_normal_dist", "use_max_normal_dist", "max_normal_dist", "normal_stiffness",
	"tail_anti_clump", "tail_anti_splay",
	"bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift", "side_wisp_scale",
]

const EVE_FRONT_BANG_PREFIXES := [
	"EzBang_In_01_", "EzBang_In_02_", "EzBang_In_03_", "EzBang_In_04_",
	"EzBang_In_05_", "EzBang_In_06_", "EzBang_In_07_", "EzBang_In_08_",
	"EzBang_Out_01_", "EzBang_Out_02_", "EzBang_Out_03_", "EzBang_Out_04_",
	"EzBang_Out_05_", "EzBang_Out_06_", "EzBang_Out_07_", "EzBang_Out_08_",
]

const EVE_SIDE_HAIR_PREFIXES := [
	"EzHair_EarR_",
	"EzHair_EarL_",
]

const EVE_TAIL_PREFIXES := [
	"Ab-TL-HairB",
	"EzTail_01_",
	"EzTail_02_",
	"EzTail_03_",
	"EzTail_04_",
	"EzTail_05_",
	"EzTail_06_",
	"EzTail_07_",
	"EzTail_08_",
	"EzTail_09_",
	"EzTail_10_",
	"EzTail_11_",
	"EzTail_12_",
	"EzTail_13_",
	"EzTail_14_",
]

const TACHY_HAIR_PREFIXES := [
	"Ab_Hair_R4_", "Ab_Hair_R3_", "Ab_Hair_R2_", "Ab_Hair_R1_",
	"Ab_Hair_KR", "Ab_Hair_KL",
	"Ab_Hair_L1_", "Ab_Hair_L2_", "Ab_Hair_L3_", "Ab_Hair_L4_",
]

const PRESETS := {
	"Natural": {
		"stiffness": 0.72,
		"lateral_stiffness": 0.24,
		"bend_stiffness": 0.14,
		"stretch_stiffness": 0.80,
		"damping": 0.045,
		"local_range_scale": 1.25,
		"local_range_stiffness": 0.12,
		"face_clearance_mm": 1.5,
		"gravity_scale": 1.05,
		"bang_alpha_stiff": 0.78,
		"bang_bend_stiffness": 0.58,
		"bang_max_bend_deg": 28.0,
		"bang_lift": 1.00,
		"side_wisp_scale": 0.45,
		"wind_strength": 0.00,
		"iterations": 3,
		"substeps": 2,
	},
	"Silky": {
		"stiffness": 0.58,
		"lateral_stiffness": 0.12,
		"bend_stiffness": 0.06,
		"stretch_stiffness": 0.72,
		"damping": 0.024,
		"local_range_scale": 1.85,
		"local_range_stiffness": 0.03,
		"face_clearance_mm": 1.5,
		"gravity_scale": 1.20,
		"bang_alpha_stiff": 0.65,
		"bang_bend_stiffness": 0.48,
		"bang_max_bend_deg": 36.0,
		"bang_lift": 1.35,
		"side_wisp_scale": 0.55,
		"wind_strength": 0.00,
		"iterations": 3,
		"substeps": 2,
	},
	"Free Flow": {
		"stiffness": 0.52,
		"lateral_stiffness": 0.08,
		"bend_stiffness": 0.03,
		"stretch_stiffness": 0.68,
		"damping": 0.015,
		"local_range_scale": 2.50,
		"local_range_stiffness": 0.01,
		"face_clearance_mm": 1.5,
		"gravity_scale": 1.15,
		"bang_alpha_stiff": 0.78,
		"bang_bend_stiffness": 0.56,
		"bang_max_bend_deg": 32.0,
		"bang_lift": 1.25,
		"side_wisp_scale": 0.45,
		"wind_strength": 0.28,
		"iterations": 3,
		"substeps": 2,
	},
	"Stiff": {
		"stiffness": 0.96,
		"lateral_stiffness": 0.78,
		"bend_stiffness": 0.72,
		"stretch_stiffness": 0.95,
		"damping": 0.26,
		"local_range_scale": 0.30,
		"local_range_stiffness": 0.90,
		"face_clearance_mm": 1.5,
		"gravity_scale": 0.40,
		"bang_alpha_stiff": 1.00,
		"bang_bend_stiffness": 0.94,
		"bang_max_bend_deg": 6.0,
		"bang_lift": 0.15,
		"side_wisp_scale": 0.15,
		"wind_strength": 0.00,
		"iterations": 4,
		"substeps": 2,
	},
	"Wind Test": {
		"stiffness": 0.66,
		"lateral_stiffness": 0.18,
		"bend_stiffness": 0.10,
		"stretch_stiffness": 0.76,
		"damping": 0.035,
		"local_range_scale": 1.75,
		"local_range_stiffness": 0.06,
		"face_clearance_mm": 1.5,
		"gravity_scale": 0.95,
		"bang_alpha_stiff": 0.72,
		"bang_bend_stiffness": 0.52,
		"bang_max_bend_deg": 36.0,
		"bang_lift": 1.40,
		"side_wisp_scale": 0.50,
		"wind_strength": 1.80,
		"iterations": 3,
		"substeps": 2,
	},
}

var params := {
	"enabled": true,
	"enable_standard": true,
	"enable_stretch": true,
	"enable_bend": true,
	"enable_stitch": false,
	"enable_local_range": true,
	"stiffness": 0.72,
	"lateral_stiffness": 0.24,
	"shear_stiffness": 1.0,
	"stretch_limit": 1.0,
	"compression_limit": 1.0,
	"standard_use_substep": false,
	"bend_stiffness": 0.14,
	"bend_curvature": 1.0,
	"bend_flatness": 0.0,
	"bend_max_angle_deg": 180.0,
	"bend_use_substep": false,
	"stretch_stiffness": 0.80,
	"allowed_stretch": 0.04,
	"stretch_rigid_factor": 0.0,
	"stretch_use_substep": false,
	"stitch_stiffness": 0.0,
	"allowed_stitch_distance": 0.05,
	"stitch_use_substep": false,
	"damping": 0.045,
	"local_range_scale": 1.25,
	"local_range_max_cm": -1.0,
	"local_range_stiffness": 0.12,
	"particle_friction": 0.0,
	"particle_radius": 0.0,
	"world_damp_loc": 0.0,
	"world_damp_rot": 0.0,
	"radius_scale": 1.0,
	"wind_scale": 1.0,
	"pin_mode": 0,
	"fixed_vertex_alpha": 10,
	"top_pin_band": 0.10,
	"particle_mass": 15.0,
	"double_sided": true,
	"dummy_bone_length": 0.0,
	"limit_angle": 180.0,
	"use_mesh_topology": true,
	"use_substep_collidable": true,
	"use_fixed_timestep": true,
	"teleport_velocity": 1500.0,
	"reset_after_teleport": true,
	"target_framerate": 60.0,
	"slow_motion_factor": 1.0,
	"use_blend_translation": false,
	"min_translation_blend": 0.0,
	"max_translation_blend": 1.0,
	"simulation_method": 0,
	"use_min_normal_dist": false,
	"min_normal_dist": -0.04,
	"use_max_normal_dist": false,
	"max_normal_dist": 0.24,
	"normal_stiffness": 1.00,
	"face_clearance_mm": 1.5,
	"gravity_scale": 1.05,
	"bang_alpha_stiff": 0.78,
	"bang_bend_stiffness": 0.58,
	"bang_max_bend_deg": 32.0,
	"bang_lift": 1.15,
	"side_wisp_scale": 0.45,
	"wind_strength": 0.00,
	"wind_dir": Vector3(1.0, 0.18, 0.35),
	"wind_azimuth_deg": 20.0,
	"wind_elevation_deg": 10.0,
	"wind_gust": 0.45,
	"wind_freq": 4.2,
	"iterations": 3,
	"substeps": 2,
	"debug_sim_mesh": false,
	"bone_mapping": true,
	"debug_bones": false,
	"debug_skeleton": false,
	"debug_colliders": false,
}

var rig: Skeleton3D
var head_bone := -1
var _head_rest := Transform3D.IDENTITY
var _head_rest_inv := Transform3D.IDENTITY
var _face_center_local := Vector3.ZERO
var _head_radius := 0.080
var _head_sph_center := Vector3.ZERO
var _head_sph_r := 0.080
var _h_head_r := 0.080
var _has_head_sphere := false
var ground_plane_enabled := true
var ground_plane_y := 0.045
var _has_explicit_ground_plane := false
var _hg_n := Vector3.UP
var _hg_d := -100.0
var _hg_inv_s := 1.0
var _rg_n := Vector3.UP
var _rg_d := -100.0
var _rg_inv_s := 1.0
var _min_ground_clr_seen := INF
var _neck_bone := -1
var _chest_bone := -1
var _spine_bone := -1
var _pelvis_bone := -1
var _l_uarm_bone := -1
var _l_farm_bone := -1
var _l_hand_bone := -1
var _r_uarm_bone := -1
var _r_farm_bone := -1
var _r_hand_bone := -1
var _l_thigh_bone := -1
var _l_calf_bone := -1
var _l_foot_bone := -1
var _r_thigh_bone := -1
var _r_calf_bone := -1
var _r_foot_bone := -1

# Precomputed rest bone-local collider descriptors.
var _torso_box_bones := PackedInt32Array()
var _torso_box_local_xf: Array[Transform3D] = []
var _torso_box_half := PackedVector3Array()
var _chest_sph_local := PackedVector3Array()
var _chest_sph_r0 := 0.065
var _rchest_c := PackedVector3Array()
var _hchest_c := PackedVector3Array()
var _chest_r := 0.065
var _chest_cnt := 0
var _r_chest_min := Vector3.ZERO
var _r_chest_max := Vector3.ZERO
var _h_chest_min := Vector3.ZERO
var _h_chest_max := Vector3.ZERO
var _thigh_off_a := PackedVector3Array()
var _thigh_off_b := PackedVector3Array()
var _calf_off_a := PackedVector3Array()
var _calf_off_b := PackedVector3Array()

# Live per-tick collider buffers in rig space and head space (no shoulder/hand spheres).
var _rbox_xf: Array[Transform3D] = []
var _rbox_inv: Array[Transform3D] = []
var _rbox_half := PackedVector3Array()
var _hbox_xf: Array[Transform3D] = []
var _hbox_inv: Array[Transform3D] = []
var _hbox_half := PackedVector3Array()
var _box_cnt := 0

var _rcap_a := PackedVector3Array()
var _rcap_b := PackedVector3Array()
var _rcap_ab := PackedVector3Array()
var _rcap_inv_l2 := PackedFloat32Array()
var _rcap_ra := PackedFloat32Array()
var _rcap_rb := PackedFloat32Array()
var _rcap_dr := PackedFloat32Array()
var _hcap_a := PackedVector3Array()
var _hcap_b := PackedVector3Array()
var _hcap_ab := PackedVector3Array()
var _hcap_inv_l2 := PackedFloat32Array()
var _hcap_ra := PackedFloat32Array()
var _hcap_rb := PackedFloat32Array()
var _hcap_dr := PackedFloat32Array()
var _rcap_cnt := 0
var _larm_cap_end := 0
var _arm_cap_cnt := 0
var _leg_cap_cnt := 0
var _neck_cap_idx := -1
var _r_torso_min := Vector3.ZERO
var _r_torso_max := Vector3.ZERO
var _r_larm_min := Vector3.ZERO
var _r_larm_max := Vector3.ZERO
var _r_rarm_min := Vector3.ZERO
var _r_rarm_max := Vector3.ZERO
var _r_leg_min := Vector3.ZERO
var _r_leg_max := Vector3.ZERO
var _h_torso_min := Vector3.ZERO
var _h_torso_max := Vector3.ZERO
var _h_larm_min := Vector3.ZERO
var _h_larm_max := Vector3.ZERO
var _h_rarm_min := Vector3.ZERO
var _h_rarm_max := Vector3.ZERO
var _h_neck_min := Vector3.ZERO
var _h_neck_max := Vector3.ZERO
var _h_leg_min := Vector3.ZERO
var _h_leg_max := Vector3.ZERO
var _tail_h_min := Vector3.ZERO
var _tail_h_max := Vector3.ZERO
var _hair_p_end := 0
var _tail_seg_a := PackedInt32Array()
var _tail_seg_b := PackedInt32Array()
var _tail_seg_cnt := 0
var _wing_starts := PackedInt32Array()
var _wing_ends := PackedInt32Array()
var _wing_anchors := PackedInt32Array()
var _wing_skip_uarm := PackedInt32Array()
var _wing_cnt := 0
var _z_bf := PackedVector3Array()
var _prev_actor_xf := Transform3D.IDENTITY
var _last_actor_speed := Vector3.ZERO
var _has_actor_prev := false
var _wing_peak_seen := 0.0
var _wing_peak_seen_sq := 0.0
var _wing_bone_cnt := 0
var _wing_strand_ids: Array[int] = []
var _setup_wing_specs: Array[Dictionary] = []
var _setup_front_cloth: Dictionary = {}
var _tie_strand_ids: Array[int] = []
var _flap_strand_ids: Array[int] = []
var _front_starts := PackedInt32Array()
var _front_ends := PackedInt32Array()
var _front_zones := PackedInt32Array()
var _front_sides := PackedInt32Array()
var _front_cnt := 0
var _tie_bone_cnt := 0
var _flap_bone_cnt := 0
var _tie_peak_seen := 0.0
var _tie_peak_seen_sq := 0.0
var _flap_peak_seen := 0.0
var _flap_peak_seen_sq := 0.0
var _tie_min_front_clr := 99.0
var _flap_min_front_clr := 99.0
# 이브 넥타이 네이티브 EzClothSolver + LayeredSpring(가슴 백킹 + 라이브 앞 플랩) 상태.
var use_native_necktie := true
var necktie_layered_enabled := true
var _tie_cloth: NativeCloth = null
var _tie_p_ids: Array[int] = []
var _tie_flap_p_ids: Array[int] = []
var _tie_chest_tris := PackedInt32Array()
var _tie_flap_tris := PackedInt32Array()
var _tie_native_dirty := true
var _tie_native_reset := true
var _tie_last_layered_stats := {}
var _tie_native_solve_us := 0.0
# 매 프레임 힙 할당을 제거하기 위한 네이티브 넥타이 재사용 버퍼.
var _tie_targets := PackedVector3Array()
var _tie_ref_live := PackedVector3Array()
var _tie_shapes: Array = []
var _setup_hair_rig_meta: Dictionary = {}
var _cloth_bone_set: Dictionary = {}
var _bang_layers: Dictionary = {}
var _bang_cols: Dictionary = {}

var part_params: Dictionary = {}
var selected_part := "all"
var show_stiff_overlay := false
var heatmap_mode := "alpha"
var heatmap_curve: Dictionary = {}

# Per-zone tick caches (size 5).
var _z_stiff := PackedFloat32Array()
var _z_lat := PackedFloat32Array()
var _z_bend := PackedFloat32Array()
var _z_stretch := PackedFloat32Array()
var _z_allowed_stretch := PackedFloat32Array()
var _z_stretch_mult := PackedFloat32Array()
var _z_step_keep := PackedFloat32Array()
var _z_range_scale := PackedFloat32Array()
var _z_range_stiff := PackedFloat32Array()
var _z_friction := PackedFloat32Array()
var _z_prad := PackedFloat32Array()
var _z_wdamp_loc := PackedFloat32Array()
var _z_wdamp_rot := PackedFloat32Array()
var _z_grav := PackedFloat32Array()
var _z_wind := PackedFloat32Array()
var _z_enabled := PackedFloat32Array()
var _z_en_std := PackedFloat32Array()
var _z_en_stretch := PackedFloat32Array()
var _z_en_bend := PackedFloat32Array()
var _z_en_range := PackedFloat32Array()
var _z_use_min_nd := PackedFloat32Array()
var _z_min_nd := PackedFloat32Array()
var _z_use_max_nd := PackedFloat32Array()
var _z_max_nd := PackedFloat32Array()
var _z_nd_stiff := PackedFloat32Array()
var _z_stretch_lim := PackedFloat32Array()
var _z_comp_lim := PackedFloat32Array()
var _z_shear := PackedFloat32Array()
var _z_std_sub := PackedInt32Array()
var _z_str_rigid := PackedFloat32Array()
var _z_str_sub := PackedInt32Array()
var _z_bend_curv := PackedFloat32Array()
var _z_bend_flat := PackedFloat32Array()
var _z_bend_max_ang := PackedFloat32Array()
var _z_bend_sub := PackedInt32Array()
var _z_en_stitch := PackedFloat32Array()
var _z_stitch := PackedFloat32Array()
var _z_stitch_dist := PackedFloat32Array()
var _z_stitch_sub := PackedInt32Array()
var _z_lr_max_cm := PackedFloat32Array()
var _z_use_blend_loc := PackedInt32Array()
var _z_min_blend_loc := PackedFloat32Array()
var _z_max_blend_loc := PackedFloat32Array()
var _z_inv_mass_scale := PackedFloat32Array()
var _z_slow_mo := PackedFloat32Array()
var _z_prev_slow_mo := PackedFloat32Array()
var _z_slow_ratio := PackedFloat32Array()
var _z_sub_dt2 := PackedFloat32Array()
var _z_sim_method := PackedInt32Array()
var _z_dist_k := PackedFloat32Array()
var _z_dist_max := PackedFloat32Array()
var _z_dist_nk := PackedFloat32Array()
var _z_dist_min_n := PackedFloat32Array()
var _z_dist_max_n := PackedFloat32Array()
var _all_std_limits_default := true
var _asl_stretch_lim := PackedFloat32Array()
var _asl_comp_lim := PackedFloat32Array()
var _astitch_a := PackedInt32Array()
var _astitch_b := PackedInt32Array()
var _astitch_len := PackedFloat32Array()
var _astitch_k := PackedFloat32Array()
var _astitch_cnt := 0
var _z_bang_alpha := 0.78
var _z_bang_bend := 0.58
var _z_bang_rad := 0.558
var _z_bang_lift := 1.15
var _z_side_scale := 0.45
var _z_clump := 1.0
var _z_splay := 1.0

var _setup_skin := PackedVector3Array()
var _setup_alpha_pts := PackedVector3Array()
var _setup_alpha_vals := PackedFloat32Array()
var _zone_chain_specs: Dictionary = {}
var _tail_tie_bone := -1
var _tail_tie_rest := Transform3D.IDENTITY
var _tail_strand_ids: Array[int] = []
var _side_strand_ids: Array[int] = []
var _bang_strand_ids: Array[int] = []
var _tachy_strand_ids: Array[int] = []
var _chain_groups: Array[Dictionary] = []     # {zone, is_tail, count, ...}
var _sep_rung_c := PackedVector3Array()
var _sep_rung_d := PackedVector3Array()

# Flat btCloth particle buffers (in Head-local space).
var p_pos := PackedVector3Array()
var p_prev := PackedVector3Array()
var p_rest := PackedVector3Array()
var p_norm := PackedVector3Array()
var p_support := PackedFloat32Array()
var p_inv_mass := PackedFloat32Array()
var p_max_dist := PackedFloat32Array()
var p_base_max_dist := PackedFloat32Array()
var p_sheet := PackedInt32Array()
var p_row := PackedInt32Array()
var p_strand_id := PackedInt32Array()
var p_zone := PackedInt32Array()
var p_vtx_stiff := PackedFloat32Array()
var p_base_vtx_stiff := PackedFloat32Array()
var p_t := PackedFloat32Array()
var p_alpha_restore := PackedFloat32Array()
var p_alpha_wind := PackedFloat32Array()
var p_tail_slot := PackedInt32Array()
var p_layer_gain := PackedFloat32Array()
var p_anchor_bone := PackedInt32Array()
var p_anchor_local := PackedVector3Array()
var p_anchor_norm_local := PackedVector3Array()
var p_front_allow_back := PackedFloat32Array()
var p_front_max_fwd := PackedFloat32Array()
var p_live_norm := PackedVector3Array()
var p_force_lock := PackedInt32Array()
var _vtx_alpha_sampled := false

# Flat link & bone-mapping buffers compiled once at setup.
var _sl_a := PackedInt32Array()
var _sl_b := PackedInt32Array()
var _sl_kind := PackedInt32Array()
var _sl_len := PackedFloat32Array()
var _sl_curve := PackedFloat32Array()
var _sl_cnt := 0
var _bl_a := PackedInt32Array()
var _bl_b := PackedInt32Array()
var _bl_len := PackedFloat32Array()
var _bl_curve := PackedFloat32Array()
var _bl_cnt := 0
var _tl_anchor := PackedInt32Array()
var _tl_idx := PackedInt32Array()
var _tl_max_len := PackedFloat32Array()
var _tl_curve := PackedFloat32Array()
var _tl_cnt := 0
var _p_range_curve := PackedFloat32Array()
var _has_sl_curve := false
var _has_bl_curve := false
var _has_tl_curve := false
var _has_range_curve := false
var _tick_col_scale := 1.0
var _tick_head_r := 0.0
var _tick_torso_r := 0.130
var _tick_has_prad := false
var _tick_has_fric := false
var _tick_max_prad := 0.0
var _all_std_on := true
var _all_bend_on := true
var _all_stretch_on := true
var _all_range_on := true
var _any_std_on := true
var _any_bend_on := true
var _any_stretch_on := true

# Precompiled active solver caches (rebuilt only when params/curves/alpha weights change).
var _sim_cache_dirty := true
var _last_cache_sig := -1.0
var _h_head_min_y := -1.0
var _asl_a := PackedInt32Array()
var _asl_b := PackedInt32Array()
var _asl_len := PackedFloat32Array()
var _asl_ka := PackedFloat32Array()
var _asl_kb := PackedFloat32Array()
var _asl_cnt := 0
var _abl_a := PackedInt32Array()
var _abl_b := PackedInt32Array()
var _abl_len := PackedFloat32Array()
var _abl_ka := PackedFloat32Array()
var _abl_kb := PackedFloat32Array()
var _abl_cnt := 0
var _atl_anc := PackedInt32Array()
var _atl_idx := PackedInt32Array()
var _atl_max_l := PackedFloat32Array()
var _atl_max_l2 := PackedFloat32Array()
var _atl_zs := PackedFloat32Array()
var _atl_cnt := 0
var _act_free_ids := PackedInt32Array()
var _act_free_cnt := 0
var _disabled_p_ids := PackedInt32Array()
var _act_hair_all := PackedInt32Array()
var _act_hair_grp := PackedInt32Array()
var _p_lim := PackedFloat32Array()
var _p_force := PackedVector3Array()
var _p_head_r_rest := PackedFloat32Array()
var _p_restore_k := PackedFloat32Array()
var _p_hang_k := PackedFloat32Array()
var _p_drag_k := PackedFloat32Array()
var _p_wind_k := PackedFloat32Array()
var _p_tail_sway_k := PackedFloat32Array()
var _p_bang_lift_k := PackedFloat32Array()
var _p_phase_off := PackedFloat32Array()

var _bone_idx := PackedInt32Array()
var _bone_l0a := PackedInt32Array()
var _bone_l0b := PackedInt32Array()
var _bone_r0a := PackedInt32Array()
var _bone_r0b := PackedInt32Array()
var _bone_l1a := PackedInt32Array()
var _bone_l1b := PackedInt32Array()
var _bone_r1a := PackedInt32Array()
var _bone_r1b := PackedInt32Array()
var _bone_f0 := PackedFloat32Array()
var _bone_f1 := PackedFloat32Array()
var _bone_rf: Array[Basis] = []
var _bone_rloc_b: Array[Basis] = []
var _bone_roff := PackedVector3Array()
var _bone_is_wing := PackedInt32Array()
var _bone_cnt := 0
var _cached_quad_stats: Dictionary = {}

# btCloth spring links.
# kind: 0 = structural vertical, 1 = quad width rung, 2 = quad diagonal shear, 3 = inter-card cohesion
var standard_links: Array[Dictionary] = [] # {a, b, len, kind, lateral}
var stretch_links: Array[Dictionary] = []  # {anchor, idx, max_len}
var bend_links: Array[Dictionary] = []     # {a, b, len}
var sim_quads: Array[Dictionary] = []      # {a, b, c, d, zone}
var strands: Array[Dictionary] = []        # {name, sheet, zone, rows, cols, left_ids, right_ids, particles, bones, bone_u, rest_locals, rest_frames, bone_rest_offsets, seg_lens, rest_dirs}

# Debug wireframe & quad strip visualization (world space, top_level).
var debug_mesh := MeshInstance3D.new()
var _imm := ImmediateMesh.new()
var _debug_mat := StandardMaterial3D.new()
var heatmap_mesh := MeshInstance3D.new()
var _hm_imm := ImmediateMesh.new()
var _hm_mat := ShaderMaterial.new()
# 솔리드 충돌체 및 3상태 충돌 파티클(비활성/활성/충돌중) 시각화 메시.
var collider_mesh := MeshInstance3D.new()
var _col_imm := ImmediateMesh.new()
var _col_mat := ShaderMaterial.new()
var col_pts_mesh := MeshInstance3D.new()
var _col_pts_imm := ImmediateMesh.new()
var _col_pts_mat := ShaderMaterial.new()
var last_col_particle_stats := {"disabled": 0, "active": 0, "colliding": 0}

var previous := Transform3D.IDENTITY
var last_speed := Vector3.ZERO
var _last_grav_local := Vector3.DOWN * 9.81
var _clock := 0.0
var fresh := true
var _min_gap_seen := INF
var _peak_seen := 0.0
var _peak_seen_sq := 0.0
var _active_preset := "Natural"
var _total_bones := 0
var source_label := ""
var last_solve_us := 0
var last_wind_vec := Vector3.ZERO

func set_wind_angles(az_deg: float, el_deg: float) -> void:
	params["wind_azimuth_deg"] = az_deg
	params["wind_elevation_deg"] = el_deg
	var az: float = deg_to_rad(az_deg)
	var el: float = deg_to_rad(el_deg)
	params["wind_dir"] = Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el)).normalized()

func last_solve_ms() -> float:
	return float(last_solve_us) / 1000.0

func _init() -> void:
	_debug_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_debug_mat.vertex_color_use_as_albedo = true
	_debug_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_debug_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_debug_mat.no_depth_test = true
	debug_mesh.mesh = _imm
	debug_mesh.material_override = _debug_mat
	debug_mesh.top_level = true
	debug_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	debug_mesh.visible = false
	var hm_shader := Shader.new()
	hm_shader.code = """shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
void fragment() {
	ALBEDO = COLOR.rgb * 0.65;
	EMISSION = COLOR.rgb * 0.42;
	ROUGHNESS = 0.78;
	SPECULAR = 0.15;
	ALPHA = 1.0;
}
"""
	_hm_mat.shader = hm_shader
	heatmap_mesh.mesh = _hm_imm
	heatmap_mesh.material_override = _hm_mat
	heatmap_mesh.top_level = true
	heatmap_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	heatmap_mesh.visible = false
	debug_mesh.add_child(heatmap_mesh)
	# 솔리드 충돌체: 100% 불투명 3D 입체 셰이딩 + 프레넬 외곽 강조.
	var col_shader := Shader.new()
	col_shader.code = """shader_type spatial;
render_mode cull_back, depth_draw_opaque;
void fragment() {
	float rim = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.2);
	ALBEDO = COLOR.rgb * 0.86;
	EMISSION = COLOR.rgb * (0.14 + rim * 0.24);
	ROUGHNESS = 0.42;
	SPECULAR = 0.35;
	ALPHA = 1.0;
}
"""
	_col_mat.shader = col_shader
	collider_mesh.mesh = _col_imm
	collider_mesh.material_override = _col_mat
	collider_mesh.top_level = true
	collider_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	collider_mesh.visible = false
	debug_mesh.add_child(collider_mesh)
	# 3상태 파티클 마커: 내부 입자 가독성 확보를 위해 depth_test_disabled + 간이 램버트 음영 적용.
	var col_pts_shader := Shader.new()
	col_pts_shader.code = """shader_type spatial;
render_mode cull_back, depth_test_disabled, unshaded;
void fragment() {
	float ndl = clamp(dot(normalize(NORMAL), normalize(vec3(0.45, 0.82, 0.55))), 0.0, 1.0);
	ALBEDO = COLOR.rgb * (0.58 + 0.42 * ndl);
}
"""
	_col_pts_mat.shader = col_pts_shader
	_col_pts_mat.render_priority = 12
	col_pts_mesh.mesh = _col_pts_imm
	col_pts_mesh.material_override = _col_pts_mat
	col_pts_mesh.top_level = true
	col_pts_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	col_pts_mesh.visible = false
	debug_mesh.add_child(col_pts_mesh)
	for arr in [_z_stiff, _z_lat, _z_shear, _z_bend, _z_bend_curv, _z_bend_flat, _z_bend_max_ang, _z_stretch, _z_allowed_stretch, _z_str_rigid, _z_stretch_mult, _z_step_keep, _z_range_scale, _z_lr_max_cm, _z_range_stiff, _z_friction, _z_prad, _z_wdamp_loc, _z_wdamp_rot, _z_min_blend_loc, _z_max_blend_loc, _z_grav, _z_wind, _z_enabled, _z_en_std, _z_en_stretch, _z_en_bend, _z_en_stitch, _z_en_range, _z_use_min_nd, _z_min_nd, _z_use_max_nd, _z_max_nd, _z_nd_stiff, _z_stretch_lim, _z_comp_lim, _z_stitch, _z_stitch_dist, _z_inv_mass_scale, _z_slow_mo, _z_prev_slow_mo, _z_slow_ratio, _z_sub_dt2, _z_dist_k, _z_dist_max, _z_dist_nk, _z_dist_min_n, _z_dist_max_n]:
		arr.resize(ZONE_COUNT)
	for iarr in [_z_std_sub, _z_str_sub, _z_bend_sub, _z_stitch_sub, _z_use_blend_loc, _z_sim_method]:
		iarr.resize(ZONE_COUNT)
	_z_shear.fill(1.0)
	_z_bend_curv.fill(1.0)
	_z_bend_max_ang.fill(180.0)
	_z_stitch_dist.fill(0.05)
	_z_lr_max_cm.fill(-1.0)
	_z_max_blend_loc.fill(1.0)
	_z_slow_mo.fill(1.0)
	_z_prev_slow_mo.fill(1.0)
	_z_slow_ratio.fill(1.0)
	_z_bf.resize(ZONE_COUNT)
	init_part_params()

static func sanitize_spring_curve(curve: Dictionary, base: Dictionary = DEFAULT_SPRING_CURVE) -> Dictionary:
	if curve.has("fixed_end"):
		var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
		var fs := clampf(float(curve.get("free_start", 0.75)), fe + 0.04, 1.0)
		var mx5 := clampf(float(curve.get("mid_x", 0.5 * (fe + fs))), fe + 0.01, fs - 0.01)
		var my5 := clampf(float(curve.get("mid_y", 0.50)), 0.0, 1.0)
		var fl := clampf(float(curve.get("free_floor", 0.08)), 0.0, 0.95)
		return {"fixed_end": snappedf(fe, 0.001), "free_start": snappedf(fs, 0.001), "mid_x": snappedf(mx5, 0.001), "mid_y": snappedf(my5, 0.001), "free_floor": snappedf(fl, 0.001)}
	var ry := clampf(float(curve.get("root_y", base.get("root_y", 1.0))), 0.0, 1.0)
	var mx := clampf(float(curve.get("mid_x", base.get("mid_x", 0.5))), 0.08, 0.92)
	var my := clampf(float(curve.get("mid_y", base.get("mid_y", 1.0))), 0.0, 1.0)
	var ty := clampf(float(curve.get("tip_y", base.get("tip_y", 1.0))), 0.0, 1.0)
	return {"root_y": snappedf(ry, 0.001), "mid_x": snappedf(mx, 0.001), "mid_y": snappedf(my, 0.001), "tip_y": snappedf(ty, 0.001)}

static func eval_spring_curve(t: float, curve: Dictionary) -> float:
	if curve.has("fixed_end"):
		return eval_alpha_curve(t, curve)
	var tt := clampf(t, 0.0, 1.0)
	var ry := clampf(float(curve.get("root_y", 1.0)), 0.0, 1.0)
	var mx := clampf(float(curve.get("mid_x", 0.5)), 0.08, 0.92)
	var my := clampf(float(curve.get("mid_y", 1.0)), 0.0, 1.0)
	var ty := clampf(float(curve.get("tip_y", 1.0)), 0.0, 1.0)
	if tt <= mx:
		var u := tt / mx
		var s := u * u * (3.0 - 2.0 * u)
		return lerpf(ry, my, s)
	var u2 := (tt - mx) / (1.0 - mx)
	var s2 := u2 * u2 * (3.0 - 2.0 * u2)
	return lerpf(my, ty, s2)

static func eval_alpha_curve(t: float, curve: Dictionary) -> float:
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var fs := clampf(float(curve.get("free_start", 0.75)), fe + 0.04, 1.0)
	var fl := clampf(float(curve.get("free_floor", 0.08)), 0.0, 0.95)
	if t <= fe:
		return 1.0
	if t >= fs:
		return fl
	var u := (t - fe) / (fs - fe)
	var u_mid := clampf((float(curve.get("mid_x", 0.5 * (fe + fs))) - fe) / (fs - fe), 0.08, 0.92)
	var y_mid := clampf((float(curve.get("mid_y", 0.5 * (1.0 + fl))) - fl) / maxf(1.0 - fl, 0.01), 0.04, 0.96)
	var px := log(0.5) / log(u_mid)
	var s := pow(clampf(u, 0.0, 1.0), px)
	var h := clampf(1.0 - (3.0 * s * s - 2.0 * s * s * s), 0.0, 1.0)
	var py := log(y_mid) / log(0.5)
	return lerpf(fl, 1.0, pow(maxf(h, 0.0), py))

func _make_part_dict(z: int) -> Dictionary:
	var is_wing := (z == Zone.ARM_WING)
	var is_tie := (z == Zone.NECKTIE)
	var is_flap := (z == Zone.FRONT_FLAP)
	return {
		"enabled": bool(params.get("enabled", true)),
		"enable_standard": bool(params.get("enable_standard", true)),
		"enable_stretch": bool(params.get("enable_stretch", true)),
		"enable_bend": bool(params.get("enable_bend", true)),
		"enable_stitch": bool(params.get("enable_stitch", false)),
		"enable_local_range": bool(params.get("enable_local_range", true)),
		"stiffness": 0.68 if is_wing else (0.74 if is_tie else (0.80 if is_flap else float(params.get("stiffness", 0.72)))),
		"lateral_stiffness": 0.45 if is_wing else (0.52 if is_tie else (0.58 if is_flap else float(params.get("lateral_stiffness", 0.24)))),
		"shear_stiffness": float(params.get("shear_stiffness", 1.0)),
		"stretch_limit": float(params.get("stretch_limit", 1.0)),
		"compression_limit": float(params.get("compression_limit", 1.0)),
		"standard_use_substep": bool(params.get("standard_use_substep", false)),
		"bend_stiffness": 0.14 if is_wing else (0.22 if is_tie else (0.28 if is_flap else float(params.get("bend_stiffness", 0.14)))),
		"bend_curvature": float(params.get("bend_curvature", 1.0)),
		"bend_flatness": float(params.get("bend_flatness", 0.0)),
		"bend_max_angle_deg": float(params.get("bend_max_angle_deg", 180.0)),
		"bend_use_substep": bool(params.get("bend_use_substep", false)),
		"stretch_stiffness": 0.80 if is_wing else float(params.get("stretch_stiffness", 0.80)),
		"allowed_stretch": float(params.get("allowed_stretch", 0.04)),
		"stretch_rigid_factor": float(params.get("stretch_rigid_factor", 0.0)),
		"stretch_use_substep": bool(params.get("stretch_use_substep", false)),
		"stitch_stiffness": float(params.get("stitch_stiffness", 0.0)),
		"allowed_stitch_distance": float(params.get("allowed_stitch_distance", 0.05)),
		"stitch_use_substep": bool(params.get("stitch_use_substep", false)),
		"damping": 0.032 if is_wing else (0.045 if is_tie else (0.065 if is_flap else float(params.get("damping", 0.045)))),
		"local_range_scale": 2.0 if is_wing else (1.20 if is_tie else (1.00 if is_flap else float(params.get("local_range_scale", 1.25)))),
		"local_range_max_cm": float(params.get("local_range_max_cm", -1.0)),
		"local_range_stiffness": 0.0 if z == Zone.PONYTAIL else (0.04 if is_wing else (0.10 if is_tie else (0.32 if is_flap else float(params.get("local_range_stiffness", 0.12))))),
		"particle_friction": float(params.get("particle_friction", 0.0)),
		"particle_radius": float(params.get("particle_radius", 0.0)),
		"world_damp_loc": float(params.get("world_damp_loc", 0.0)),
		"world_damp_rot": float(params.get("world_damp_rot", 0.0)),
		"radius_scale": float(params.get("radius_scale", 1.0)),
		"pin_mode": int(params.get("pin_mode", 0)),
		"fixed_vertex_alpha": int(params.get("fixed_vertex_alpha", 10)),
		"top_pin_band": float(params.get("top_pin_band", 0.10)),
		"particle_mass": float(params.get("particle_mass", 15.0)),
		"double_sided": bool(params.get("double_sided", true)),
		"dummy_bone_length": float(params.get("dummy_bone_length", 0.0)),
		"limit_angle": float(params.get("limit_angle", 180.0)),
		"use_mesh_topology": bool(params.get("use_mesh_topology", true)),
		"use_substep_collidable": bool(params.get("use_substep_collidable", true)),
		"use_fixed_timestep": bool(params.get("use_fixed_timestep", true)),
		"teleport_velocity": float(params.get("teleport_velocity", 1500.0)),
		"reset_after_teleport": bool(params.get("reset_after_teleport", true)),
		"target_framerate": float(params.get("target_framerate", 60.0)),
		"slow_motion_factor": float(params.get("slow_motion_factor", 1.0)),
		"use_blend_translation": bool(params.get("use_blend_translation", false)),
		"min_translation_blend": float(params.get("min_translation_blend", 0.0)),
		"max_translation_blend": float(params.get("max_translation_blend", 1.0)),
		"simulation_method": int(params.get("simulation_method", 0)),
		"use_min_normal_dist": bool(DEFAULT_NORMAL_RANGES[z].use_min_normal_dist),
		"min_normal_dist": float(DEFAULT_NORMAL_RANGES[z].min_normal_dist),
		"use_max_normal_dist": bool(DEFAULT_NORMAL_RANGES[z].use_max_normal_dist),
		"max_normal_dist": float(DEFAULT_NORMAL_RANGES[z].max_normal_dist),
		"normal_stiffness": float(DEFAULT_NORMAL_RANGES[z].normal_stiffness),
		"gravity_scale": float(params.get("gravity_scale", 1.05)),
		"wind_scale": 1.15 if is_wing else (0.90 if is_tie else (0.55 if is_flap else 1.0)),
		"tail_anti_clump": 1.0,
		"tail_anti_splay": 1.0,
		"bang_alpha_stiff": float(params.get("bang_alpha_stiff", 0.78)),
		"bang_bend_stiffness": float(params.get("bang_bend_stiffness", 0.58)),
		"bang_max_bend_deg": float(params.get("bang_max_bend_deg", 32.0)),
		"bang_lift": float(params.get("bang_lift", 1.15)),
		"side_wisp_scale": float(params.get("side_wisp_scale", 0.45)),
		"alpha_curve": (DEFAULT_ALPHA_CURVES[z] as Dictionary).duplicate(true),
		"standard_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"stretch_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"bend_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"stitch_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"local_range_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"prop_curves": {},
	}

func init_part_params() -> void:
	part_params.clear()
	for z in ALL_ZONES:
		part_params[z] = _make_part_dict(z)

func _sync_all_parts_from_global(reset_curves := false) -> void:
	for z in ALL_ZONES:
		if not part_params.has(z):
			part_params[z] = _make_part_dict(z)
			continue
		var pp: Dictionary = part_params[z]
		for k in PART_PHYS_KEYS:
			if params.has(k):
				pp[k] = 0.0 if z == Zone.PONYTAIL and k == "local_range_stiffness" else params[k]
		if reset_curves:
			pp["alpha_curve"] = (DEFAULT_ALPHA_CURVES[z] as Dictionary).duplicate(true)
			for ckey in SPRING_CURVE_KEYS:
				pp[ckey] = DEFAULT_SPRING_CURVE.duplicate(true)
			pp["prop_curves"] = {}
			pp["wind_scale"] = 1.15 if z == Zone.ARM_WING else (0.90 if z == Zone.NECKTIE else (0.55 if z == Zone.FRONT_FLAP else 1.0))
			pp["tail_anti_clump"] = 1.0
			pp["tail_anti_splay"] = 1.0
			var nr: Dictionary = DEFAULT_NORMAL_RANGES[z]
			pp["use_min_normal_dist"] = bool(nr.use_min_normal_dist)
			pp["min_normal_dist"] = float(nr.min_normal_dist)
			pp["use_max_normal_dist"] = bool(nr.use_max_normal_dist)
			pp["max_normal_dist"] = float(nr.max_normal_dist)
			pp["normal_stiffness"] = float(nr.normal_stiffness)

func _target_zones_for_part(part_name: String) -> Array[int]:
	if part_name == "all" or part_name == "":
		var active: Array[int] = []
		for z in ALL_ZONES:
			for st in strands:
				if int(st.zone) == z:
					active.append(z)
					break
		return active
	if NAME_TO_ZONE.has(part_name):
		return [int(NAME_TO_ZONE[part_name])]
	return []

func set_global_param(key: String, val: Variant) -> void:
	if key == "solve_stitch":
		key = "stitch_stiffness"
		if float(val) > 0.001:
			set_global_param("enable_stitch", true)
	elif key == "distance_max_cm":
		key = "local_range_max_cm"
	if key == "bone_mapping" and not bool(val) and params.bone_mapping and rig:
		# Some clips omit hair tracks. Release the last simulated transforms.
		for index in _bone_idx:
			rig.reset_bone_pose(index)
		if _tail_tie_bone >= 0:
			rig.reset_bone_pose(_tail_tie_bone)
	params[key] = val
	if key in PART_PHYS_KEYS:
		for z in part_params:
			if z != Zone.PONYTAIL or key != "local_range_stiffness":
				(part_params[z] as Dictionary)[key] = val
				if key in ["fixed_vertex_alpha", "pin_mode", "top_pin_band"]:
					recompute_zone_alpha_weights(int(z))
		_sim_cache_dirty = true

func apply_preset_to_part(part_name: String, preset_name: String) -> void:
	if not PRESETS.has(preset_name):
		return
	if part_name == "all" or part_name == "":
		apply_preset(preset_name)
		return
	var p: Dictionary = PRESETS[preset_name]
	for z in _target_zones_for_part(part_name):
		var pp: Dictionary = part_params[z]
		for k in p:
			if k in PART_PHYS_KEYS and (z != Zone.PONYTAIL or k != "local_range_stiffness"):
				pp[k] = p[k]

func set_part_param(part_name: String, key: String, val: Variant) -> void:
	if key == "solve_stitch":
		key = "stitch_stiffness"
		if float(val) > 0.001:
			set_part_param(part_name, "enable_stitch", true)
	elif key == "distance_max_cm":
		key = "local_range_max_cm"
	if part_name == "all" or part_name == "":
		set_global_param(key, val)
		return
	if not NAME_TO_ZONE.has(part_name):
		return
	var z: int = int(NAME_TO_ZONE[part_name])
	if not part_params.has(z):
		part_params[z] = _make_part_dict(z)
	(part_params[z] as Dictionary)[key] = val
	if (z == Zone.FRONT_BANG and key in ["bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift"]) or (z == Zone.SIDE_HAIR and key == "side_wisp_scale"):
		params[key] = val
	if key in ["fixed_vertex_alpha", "pin_mode", "top_pin_band"]:
		recompute_zone_alpha_weights(z)
	if z == Zone.NECKTIE:
		_tie_native_dirty = true
	_sim_cache_dirty = true

func set_part_prop_curves(part_name: String, curves_dict: Dictionary) -> void:
	for z in _target_zones_for_part(part_name):
		if not part_params.has(z):
			part_params[z] = _make_part_dict(z)
		var pp: Dictionary = part_params[z]
		var dst: Dictionary = pp.get("prop_curves", {}) if pp.get("prop_curves", {}) is Dictionary else {}
		for pk in curves_dict:
			var raw_v: Variant = curves_dict[pk]
			if raw_v is Dictionary:
				dst[str(pk)] = sanitize_spring_curve(raw_v, DEFAULT_SPRING_CURVE)
			else:
				dst.erase(str(pk))
		pp["prop_curves"] = dst
	recompute_spring_curves()
	_sim_cache_dirty = true
	# 넥타이/앞 플랩 플랫 버퍼 구성 후 네이티브 EzClothSolver + LayeredSpring 솔버를 초기화한다.
	_collect_necktie_native_ids()
	_tie_native_dirty = true
	if use_native_necktie and not _tie_p_ids.is_empty():
		_rebuild_native_necktie()

func _sanitize_curve(curve: Dictionary, base: Dictionary) -> Dictionary:
	var fe := clampf(float(curve.get("fixed_end", base.get("fixed_end", 0.10))), 0.0, 0.92)
	var fs := clampf(float(curve.get("free_start", base.get("free_start", 0.75))), fe + 0.04, 1.0)
	var mx := clampf(float(curve.get("mid_x", base.get("mid_x", 0.5 * (fe + fs)))), fe + 0.01, fs - 0.01)
	var my := clampf(float(curve.get("mid_y", base.get("mid_y", 0.50))), 0.0, 1.0)
	var fl := clampf(float(curve.get("free_floor", base.get("free_floor", 0.08))), 0.0, 0.95)
	return {"fixed_end": snappedf(fe, 0.001), "free_start": snappedf(fs, 0.001), "mid_x": snappedf(mx, 0.001), "mid_y": snappedf(my, 0.001), "free_floor": snappedf(fl, 0.001)}

func set_part_alpha_curve(part_name: String, curve: Dictionary) -> void:
	for z in _target_zones_for_part(part_name):
		if not part_params.has(z):
			part_params[z] = _make_part_dict(z)
		var pp: Dictionary = part_params[z]
		pp["alpha_curve"] = _sanitize_curve(curve, pp.get("alpha_curve", DEFAULT_ALPHA_CURVES[z]))
		recompute_zone_alpha_weights(z)

func copy_settings_from(other) -> void:
	if other == null:
		return
	params = other.params.duplicate(true)
	selected_part = str(other.selected_part)
	var rb_changed := false
	for z in other.part_params:
		if not _zone_chain_specs.has(z):
			continue
		var src_pp: Dictionary = other.part_params[z]
		var prev_rb: Array = part_params.get(z, {}).get("root_bones", [])
		part_params[z] = src_pp.duplicate(true)
		if src_pp.has("root_bones") and src_pp.root_bones is Array and prev_rb != src_pp.root_bones:
			rb_changed = true
	if rb_changed:
		_rebuild_strands_from_specs()
	for z in _zone_chain_specs:
		recompute_zone_alpha_weights(z)
	set_wind_angles(float(params.get("wind_azimuth_deg", 20.0)), float(params.get("wind_elevation_deg", 10.0)))
	set_heatmap(bool(other.show_stiff_overlay), str(other.heatmap_mode), (other.heatmap_curve as Dictionary).duplicate(true))
	_compile_flat_buffers()
	reset_state()

func recompute_spring_curves() -> void:
	_has_sl_curve = false
	_has_bl_curve = false
	_has_tl_curve = false
	_has_range_curve = false
	_sl_curve.resize(_sl_cnt)
	for li in _sl_cnt:
		var a := _sl_a[li]
		var b := _sl_b[li]
		var za := p_zone[a]
		var pp_z: Dictionary = part_params.get(za, {})
		var pcz_s: Dictionary = pp_z.get("prop_curves", {}) if pp_z.get("prop_curves", {}) is Dictionary else {}
		var cv: Dictionary = pcz_s["stiffness"] if (pcz_s.has("stiffness") and _sl_kind[li] == 0) else pp_z.get("standard_curve", DEFAULT_SPRING_CURVE)
		var v := eval_spring_curve(0.5 * (p_t[a] + p_t[b]), cv)
		_sl_curve[li] = v
		if absf(v - 1.0) > 0.0005:
			_has_sl_curve = true
	_bl_curve.resize(_bl_cnt)
	for bi in _bl_cnt:
		var a := _bl_a[bi]
		var b := _bl_b[bi]
		var za := p_zone[a]
		var pp_b: Dictionary = part_params.get(za, {})
		var pcz_b: Dictionary = pp_b.get("prop_curves", {}) if pp_b.get("prop_curves", {}) is Dictionary else {}
		var cv: Dictionary = pcz_b["bend_stiffness"] if pcz_b.has("bend_stiffness") else pp_b.get("bend_curve", DEFAULT_SPRING_CURVE)
		var v := eval_spring_curve(0.5 * (p_t[a] + p_t[b]), cv)
		_bl_curve[bi] = v
		if absf(v - 1.0) > 0.0005:
			_has_bl_curve = true
	_tl_curve.resize(_tl_cnt)
	for ti in _tl_cnt:
		var idx := _tl_idx[ti]
		var zi := p_zone[idx]
		var pp_t: Dictionary = part_params.get(zi, {})
		var pcz_t: Dictionary = pp_t.get("prop_curves", {}) if pp_t.get("prop_curves", {}) is Dictionary else {}
		var cv: Dictionary = pcz_t["stretch_stiffness"] if pcz_t.has("stretch_stiffness") else pp_t.get("stretch_curve", DEFAULT_SPRING_CURVE)
		var v := eval_spring_curve(p_t[idx], cv)
		_tl_curve[ti] = v
		if absf(v - 1.0) > 0.0005:
			_has_tl_curve = true
	_p_range_curve.resize(p_pos.size())
	for i in p_pos.size():
		var zi := p_zone[i]
		var pp_r: Dictionary = part_params.get(zi, {})
		var pcz_r: Dictionary = pp_r.get("prop_curves", {}) if pp_r.get("prop_curves", {}) is Dictionary else {}
		var cv: Dictionary = pcz_r["local_range_scale"] if pcz_r.has("local_range_scale") else pp_r.get("local_range_curve", DEFAULT_SPRING_CURVE)
		var v := eval_spring_curve(p_t[i], cv)
		_p_range_curve[i] = v
		if absf(v - 1.0) > 0.0005:
			_has_range_curve = true
	_sim_cache_dirty = true

func set_part_spring_curve(part_name: String, curve_key: String, curve: Dictionary) -> void:
	if curve_key not in SPRING_CURVE_KEYS:
		return
	for z in _target_zones_for_part(part_name):
		if not part_params.has(z):
			part_params[z] = _make_part_dict(z)
		var pp: Dictionary = part_params[z]
		pp[curve_key] = sanitize_spring_curve(curve, pp.get(curve_key, DEFAULT_SPRING_CURVE))
	recompute_spring_curves()

func reset_part(part_name: String) -> void:
	if part_name == "all" or part_name == "":
		var needs_rebuild := false
		for z in ALL_ZONES:
			var prev_r: Array = part_params.get(z, {}).get("root_bones", [])
			var def_r := _zone_default_root_bones(z)
			if not def_r.is_empty() and prev_r != def_r:
				needs_rebuild = true
			part_params[z] = _make_part_dict(z)
			part_params[z]["root_bones"] = def_r
			recompute_zone_alpha_weights(z)
		if needs_rebuild and not _zone_chain_specs.is_empty():
			_rebuild_strands_from_specs()
		else:
			recompute_spring_curves()
		return
	for z in _target_zones_for_part(part_name):
		part_params[z] = _make_part_dict(z)
		part_params[z]["root_bones"] = _zone_default_root_bones(z)
		recompute_zone_alpha_weights(z)
	if not _zone_chain_specs.is_empty():
		_rebuild_strands_from_specs()
	else:
		recompute_spring_curves()
	if part_name == "necktie":
		_tie_native_dirty = true

func recompute_zone_alpha_weights(zone: int) -> void:
	if not part_params.has(zone):
		return
	var curve: Dictionary = part_params[zone].alpha_curve
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var fva_int := int((part_params[zone] as Dictionary).get("fixed_vertex_alpha", params.get("fixed_vertex_alpha", 10)))
	var fva_thresh := float(clampi(fva_int, 0, 255)) / 255.0
	var pin_mode_z := int((part_params[zone] as Dictionary).get("pin_mode", params.get("pin_mode", 0)))
	var top_band_z := clampf(float((part_params[zone] as Dictionary).get("top_pin_band", params.get("top_pin_band", 0.10))), 0.0, 0.5)
	for i in p_pos.size():
		if p_zone[i] != zone:
			continue
		var r := p_row[i]
		var t_eval: float = clampf(1.0 - p_base_vtx_stiff[i], 0.0, 1.0) if (zone == Zone.FRONT_BANG and _vtx_alpha_sampled) else p_t[i]
		var s: float = 1.0 if r == 0 else eval_alpha_curve(t_eval, curve)
		p_vtx_stiff[i] = s
		var locked: bool = (r == 0) or (t_eval <= fe + 0.002) or (pin_mode_z == 1 and t_eval <= top_band_z) or (i < p_force_lock.size() and p_force_lock[i] > 0) or (fva_int != 10 and (1.0 - s) <= fva_thresh)
		if locked:
			p_inv_mass[i] = 0.0
			p_pos[i] = p_rest[i]
			p_prev[i] = p_rest[i]
			p_alpha_restore[i] = 0.0
			p_alpha_wind[i] = 0.0
			if zone == Zone.SIDE_HAIR or _is_rig_space_zone(zone):
				p_max_dist[i] = 0.0
		else:
			var free_f := 1.0 - s
			p_max_dist[i] = p_base_max_dist[i]
			if zone == Zone.FRONT_BANG:
				p_inv_mass[i] = lerpf(0.20, 1.05, free_f)
				p_alpha_restore[i] = 0.0
				p_alpha_wind[i] = 1.0
			elif zone == Zone.SIDE_HAIR:
				p_inv_mass[i] = lerpf(0.10, 0.65, free_f)
				p_max_dist[i] = 0.014 if fe >= 0.68 else lerpf(0.012, 0.085, free_f)
				p_alpha_restore[i] = lerpf(0.0, 80.0, s * s)
				p_alpha_wind[i] = lerpf(0.18, 1.0, free_f)
			elif zone == Zone.PONYTAIL:
				p_inv_mass[i] = 0.14 if r == 1 else lerpf(0.20, 1.15, free_f)
				p_alpha_restore[i] = 0.0  # Alpha controls mass and pinning, not a second rest spring.
				p_alpha_wind[i] = lerpf(0.15, 1.0, free_f)
			elif zone == Zone.ARM_WING:
				p_inv_mass[i] = lerpf(0.28, 1.18, free_f)
				p_alpha_restore[i] = 0.0
				p_alpha_wind[i] = lerpf(0.20, 1.0, free_f)
			elif zone == Zone.NECKTIE:
				p_inv_mass[i] = lerpf(0.26, 1.05, free_f)
				p_alpha_restore[i] = 0.0
				p_alpha_wind[i] = lerpf(0.18, 1.0, free_f)
			elif zone == Zone.FRONT_FLAP:
				p_inv_mass[i] = lerpf(0.18, 0.72, free_f)
				p_alpha_restore[i] = 0.0
				p_alpha_wind[i] = lerpf(0.15, 0.85, free_f)
			else:
				p_inv_mass[i] = lerpf(0.18, 1.20, free_f)
				p_alpha_restore[i] = lerpf(0.0, 110.0, s * s)
				p_alpha_wind[i] = lerpf(0.18, 1.0, free_f)
	if zone == Zone.NECKTIE:
		_tie_native_dirty = true
	_sim_cache_dirty = true

func get_parts_telemetry() -> Dictionary:
	var out: Dictionary = {}
	for z in ALL_ZONES:
		var p_cnt := 0
		var lock_cnt := 0
		var act_cnt := 0
		var max_rows := 0
		var b_cnt := 0
		var st_cnt := 0
		for st in strands:
			if int(st.zone) == z:
				st_cnt += 1
				b_cnt += (st.bones as Array).size()
				max_rows = maxi(max_rows, int(st.rows))
		if st_cnt == 0:
			continue
		for i in p_pos.size():
			if p_zone[i] == z:
				p_cnt += 1
				if p_inv_mass[i] <= 0.0:
					lock_cnt += 1
				else:
					act_cnt += 1
		var pname: String = str(PART_NAMES[z])
		var pp: Dictionary = part_params.get(z, _make_part_dict(z))
		var copy := {}
		for k in pp:
			copy[k] = (pp[k] as Dictionary).duplicate(true) if pp[k] is Dictionary else pp[k]
		copy["zone"] = z
		copy["particles"] = p_cnt
		copy["bones"] = b_cnt
		copy["strands"] = st_cnt
		copy["rows"] = max_rows
		copy["locked_count"] = lock_cnt
		copy["active_count"] = act_cnt
		copy["root_bones"] = (pp.get("root_bones", _zone_default_root_bones(z)) as Array).duplicate()
		copy["available_root_bones"] = _zone_available_root_bones(z)
		out[pname] = copy
	return out

func _clear_sim_buffers() -> void:
	p_pos.clear()
	p_prev.clear()
	p_rest.clear()
	p_norm.clear()
	p_support.clear()
	p_inv_mass.clear()
	p_max_dist.clear()
	p_base_max_dist.clear()
	p_sheet.clear()
	p_row.clear()
	p_strand_id.clear()
	p_zone.clear()
	p_vtx_stiff.clear()
	p_base_vtx_stiff.clear()
	p_t.clear()
	p_alpha_restore.clear()
	p_alpha_wind.clear()
	p_tail_slot.clear()
	p_layer_gain.clear()
	p_anchor_bone.clear()
	_bang_layers.clear()
	_bang_cols.clear()
	_cloth_bone_set.clear()
	p_anchor_local.clear()
	p_anchor_norm_local.clear()
	p_front_allow_back.clear()
	p_front_max_fwd.clear()
	p_live_norm.clear()
	p_force_lock.clear()
	_sl_a.clear(); _sl_b.clear(); _sl_kind.clear(); _sl_len.clear(); _sl_cnt = 0
	_bl_a.clear(); _bl_b.clear(); _bl_len.clear(); _bl_cnt = 0
	_tl_anchor.clear(); _tl_idx.clear(); _tl_max_len.clear(); _tl_cnt = 0
	_bone_idx.clear(); _bone_l0a.clear(); _bone_l0b.clear(); _bone_r0a.clear(); _bone_r0b.clear()
	_bone_l1a.clear(); _bone_l1b.clear(); _bone_r1a.clear(); _bone_r1b.clear()
	_bone_f0.clear(); _bone_f1.clear(); _bone_rf.clear(); _bone_rloc_b.clear(); _bone_roff.clear(); _bone_is_wing.clear(); _bone_cnt = 0
	_cached_quad_stats = {}
	_tail_seg_a.clear(); _tail_seg_b.clear(); _tail_seg_cnt = 0
	_wing_starts.clear(); _wing_ends.clear(); _wing_anchors.clear(); _wing_skip_uarm.clear(); _wing_cnt = 0
	_front_starts.clear(); _front_ends.clear(); _front_zones.clear(); _front_sides.clear(); _front_cnt = 0
	_hair_p_end = 0
	_asl_a.clear(); _asl_b.clear(); _asl_len.clear(); _asl_ka.clear(); _asl_kb.clear(); _asl_stretch_lim.clear(); _asl_comp_lim.clear(); _asl_cnt = 0
	_astitch_a.clear(); _astitch_b.clear(); _astitch_len.clear(); _astitch_k.clear(); _astitch_cnt = 0
	_abl_a.clear(); _abl_b.clear(); _abl_len.clear(); _abl_ka.clear(); _abl_kb.clear(); _abl_cnt = 0
	_atl_anc.clear(); _atl_idx.clear(); _atl_max_l.clear(); _atl_max_l2.clear(); _atl_zs.clear(); _atl_cnt = 0
	_act_free_ids.clear(); _act_free_cnt = 0; _disabled_p_ids.clear(); _act_hair_all.clear(); _act_hair_grp.clear()
	_p_lim.clear(); _p_head_r_rest.clear(); _p_restore_k.clear(); _p_hang_k.clear()
	_p_drag_k.clear(); _p_wind_k.clear(); _p_tail_sway_k.clear(); _p_bang_lift_k.clear(); _p_phase_off.clear()
	_sim_cache_dirty = true
	_last_cache_sig = -1.0
	_tail_strand_ids.clear()
	_side_strand_ids.clear()
	_bang_strand_ids.clear()
	_tachy_strand_ids.clear()
	_wing_strand_ids.clear()
	_wing_bone_cnt = 0
	_wing_peak_seen = 0.0
	_wing_peak_seen_sq = 0.0
	_tie_strand_ids.clear()
	_flap_strand_ids.clear()
	_tie_bone_cnt = 0
	_flap_bone_cnt = 0
	_tie_peak_seen = 0.0
	_tie_peak_seen_sq = 0.0
	_flap_peak_seen = 0.0
	_flap_peak_seen_sq = 0.0
	_tie_min_front_clr = 99.0
	_flap_min_front_clr = 99.0
	_tie_cloth = null
	_tie_p_ids.clear()
	_tie_flap_p_ids.clear()
	_tie_native_dirty = true
	_tie_native_reset = true
	_tie_last_layered_stats = {}
	_tie_native_solve_us = 0.0
	_tie_targets.clear()
	_tie_ref_live.clear()
	_tie_shapes.clear()
	_has_actor_prev = false
	_chain_groups.clear()
	standard_links.clear()
	stretch_links.clear()
	bend_links.clear()
	sim_quads.clear()
	strands.clear()
	_total_bones = 0
	_min_gap_seen = INF
	_peak_seen = 0.0
	_peak_seen_sq = 0.0

func _clear_data() -> void:
	_clear_sim_buffers()
	_rbox_xf.clear(); _rbox_inv.clear(); _rbox_half.clear()
	_hbox_xf.clear(); _hbox_inv.clear(); _hbox_half.clear(); _box_cnt = 0
	_rcap_a.clear(); _rcap_b.clear(); _rcap_ab.clear(); _rcap_inv_l2.clear(); _rcap_ra.clear(); _rcap_rb.clear(); _rcap_dr.clear()
	_hcap_a.clear(); _hcap_b.clear(); _hcap_ab.clear(); _hcap_inv_l2.clear(); _hcap_ra.clear(); _hcap_rb.clear(); _hcap_dr.clear()
	_rcap_cnt = 0; _larm_cap_end = 0; _arm_cap_cnt = 0; _leg_cap_cnt = 0; _neck_cap_idx = -1
	_vtx_alpha_sampled = false
	_has_head_sphere = false
	_tail_tie_bone = -1
	_tail_tie_rest = Transform3D.IDENTITY
	_setup_skin = PackedVector3Array()
	_setup_alpha_pts = PackedVector3Array()
	_setup_alpha_vals = PackedFloat32Array()
	_setup_wing_specs.clear()
	_setup_front_cloth.clear()
	_setup_hair_rig_meta.clear()
	_torso_box_bones.clear(); _torso_box_local_xf.clear(); _torso_box_half.clear()
	_chest_sph_local.clear(); _rchest_c.clear(); _hchest_c.clear(); _chest_cnt = 0
	_thigh_off_a.clear(); _thigh_off_b.clear()
	_calf_off_a.clear(); _calf_off_b.clear()
	_zone_chain_specs.clear()
	init_part_params()

func _zone_default_root_bones(z: int) -> Array:
	var out: Array = []
	if not rig or not _zone_chain_specs.has(z):
		return out
	for spec in _zone_chain_specs[z]:
		var all_b: Array = spec.all_bones
		if not all_b.is_empty():
			out.append(rig.get_bone_name(int(all_b[0])))
	return out

func _zone_available_root_bones(z: int) -> Array:
	var out: Array = []
	if not rig or not _zone_chain_specs.has(z):
		return out
	var seen := {}
	var max_len := 0
	for spec in _zone_chain_specs[z]:
		max_len = maxi(max_len, (spec.all_bones as Array).size())
	for depth in range(maxi(0, max_len - 1)):
		for spec in _zone_chain_specs[z]:
			var all_b: Array = spec.all_bones
			if depth >= all_b.size() - 1:
				continue
			var bi := int(all_b[depth])
			var bname := rig.get_bone_name(bi)
			if seen.has(bname):
				continue
			seen[bname] = true
			var origin := rig.get_bone_global_rest(bi).origin if _is_rig_space_zone(z) else (_head_rest_inv * rig.get_bone_global_rest(bi)).origin
			out.append({
				"id": bname,
				"label": bname,
				"depth": depth,
				"y": snappedf(origin.y, 0.001),
				"is_default": depth == 0,
			})
	return out

func set_part_root_bones(part_name: String, bone_names: Array) -> void:
	if not rig or _zone_chain_specs.is_empty():
		return
	var targets := _target_zones_for_part(part_name)
	var changed := false
	for z in targets:
		if not _zone_chain_specs.has(z):
			continue
		var valid := {}
		for opt in _zone_available_root_bones(z):
			valid[str(opt.id)] = true
		var next: Array = []
		for bn_v in bone_names:
			var bn := str(bn_v)
			if valid.has(bn) and not next.has(bn):
				next.append(bn)
		if next.is_empty():
			next = _zone_default_root_bones(z)
		if not part_params.has(z):
			part_params[z] = _make_part_dict(z)
		var prev: Array = part_params[z].get("root_bones", [])
		if prev != next:
			part_params[z]["root_bones"] = next
			changed = true
	if changed:
		_rebuild_strands_from_specs()

func _rebuild_strands_from_specs() -> void:
	if not rig or _zone_chain_specs.is_empty():
		return
	for z_key in _zone_chain_specs:
		for spec in _zone_chain_specs[z_key]:
			for bi_v in spec.all_bones:
				rig.reset_bone_pose(int(bi_v))
	_clear_sim_buffers()
	var front_bang_strands: Array[int] = []
	var side_strands: Array[int] = []
	var tail_strands: Array[int] = []
	var tach_strands: Array[int] = []
	for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR]:
		if not _zone_chain_specs.has(z):
			continue
		var sel: Array = part_params.get(z, {}).get("root_bones", _zone_default_root_bones(z))
		var sel_set := {}
		for bn in sel:
			sel_set[str(bn)] = true
		for spec in _zone_chain_specs[z]:
			var all_b: Array = spec.all_bones
			var start_k := 0
			for k in range(all_b.size() - 1):
				if sel_set.has(rig.get_bone_name(int(all_b[k]))):
					start_k = k
			var active_bones: Array[int] = []
			for k in range(start_k, all_b.size()):
				active_bones.append(int(all_b[k]))
			if active_bones.size() >= 2:
				var tip_ov: Vector3 = spec.get("tip_override", Vector3(INF, INF, INF))
				var sid := _add_2col_card_strand(str(spec.prefix), int(spec.sheet), active_bones, _setup_skin, float(spec.max_tip_range), z, int(spec.rows), float(spec.card_width), tip_ov)
				if sid >= 0:
					if z == Zone.FRONT_BANG:
						front_bang_strands.append(sid)
						_bang_layers[sid] = str(spec.get("layer", "out"))
						_bang_cols[sid] = int(spec.get("col_idx", front_bang_strands.size() - 1))
					elif z == Zone.SIDE_HAIR: side_strands.append(sid)
					elif z == Zone.PONYTAIL: tail_strands.append(sid)
					elif z == Zone.TACHY_HAIR: tach_strands.append(sid)
	_bang_strand_ids = front_bang_strands.duplicate()
	if front_bang_strands.size() >= 2:
		if front_bang_strands.size() > 8:
			_register_anti_clump_group(front_bang_strands, 1, 0.45, 0.004, 0.010)
		else:
			_register_anti_clump_group(front_bang_strands, 1, 0.68, 0.014, 0.026)
	for st_idx in front_bang_strands:
		var st: Dictionary = strands[st_idx]
		_sample_alpha_to_rail(st.left_ids, _setup_alpha_pts, _setup_alpha_vals, true)
		_sample_alpha_to_rail(st.right_ids, _setup_alpha_pts, _setup_alpha_vals, true)
	for st_idx in side_strands:
		var st: Dictionary = strands[st_idx]
		_sample_alpha_to_rail(st.left_ids, _setup_alpha_pts, _setup_alpha_vals, false)
		_sample_alpha_to_rail(st.right_ids, _setup_alpha_pts, _setup_alpha_vals, false)
	_side_strand_ids = side_strands.duplicate()
	_tail_strand_ids = tail_strands.duplicate()
	if tail_strands.size() >= 2:
		_register_anti_clump_group(tail_strands, 2, 0.65, 0.012, 0.020, 0.04, 0.20, true)
	_tachy_strand_ids = tach_strands.duplicate()
	if tach_strands.size() >= 2:
		_register_anti_clump_group(tach_strands, 1, 0.68, 0.018, 0.036, 0.0, 0.0, false)
	var wing_strands: Array[int] = []
	if _zone_chain_specs.has(Zone.ARM_WING) and not _setup_wing_specs.is_empty():
		var sel_w: Array = part_params.get(Zone.ARM_WING, {}).get("root_bones", _zone_default_root_bones(Zone.ARM_WING))
		var sel_w_set := {}
		for bn in sel_w:
			sel_w_set[str(bn)] = true
		for wspec in _setup_wing_specs:
			var in_b: Array = wspec.in_bones
			var out_b: Array = wspec.out_bones
			var in_start := 0
			var out_start := 0
			for k in range(in_b.size() - 1):
				if sel_w_set.has(rig.get_bone_name(int(in_b[k]))):
					in_start = k
			for k in range(out_b.size() - 1):
				if sel_w_set.has(rig.get_bone_name(int(out_b[k]))):
					out_start = k
			var wsid := _add_wing_sheet(wspec, in_start, out_start)
			if wsid >= 0:
				wing_strands.append(wsid)
	_wing_strand_ids = wing_strands.duplicate()
	var tie_strands: Array[int] = []
	if _zone_chain_specs.has(Zone.NECKTIE) and _setup_front_cloth.has("tie"):
		var tspec: Dictionary = _setup_front_cloth.tie
		var tb_all: Array = tspec.get("bones", [])
		if tb_all.size() >= 2:
			var sel_t: Array = part_params.get(Zone.NECKTIE, {}).get("root_bones", _zone_default_root_bones(Zone.NECKTIE))
			var t_start := 0
			for k in range(tb_all.size() - 1):
				if sel_t.has(rig.get_bone_name(int(tb_all[k]))):
					t_start = k
			var tsid := _add_front_cloth_card(tspec, Zone.NECKTIE, t_start, 5)
			if tsid >= 0:
				tie_strands.append(tsid)
	_tie_strand_ids = tie_strands.duplicate()
	var flap_strands: Array[int] = []
	if _zone_chain_specs.has(Zone.FRONT_FLAP) and _setup_front_cloth.has("flaps"):
		var sel_f: Array = part_params.get(Zone.FRONT_FLAP, {}).get("root_bones", _zone_default_root_bones(Zone.FRONT_FLAP))
		for fspec_v in _setup_front_cloth.flaps:
			var fspec: Dictionary = fspec_v
			var fb_all: Array = fspec.get("bones", [])
			if fb_all.size() < 2:
				continue
			var f_start := 0
			for k in range(fb_all.size() - 1):
				if sel_f.has(rig.get_bone_name(int(fb_all[k]))):
					f_start = k
			var fsid := _add_front_cloth_card(fspec, Zone.FRONT_FLAP, f_start, 6)
			if fsid >= 0:
				flap_strands.append(fsid)
	_flap_strand_ids = flap_strands.duplicate()
	for z in _zone_chain_specs:
		recompute_zone_alpha_weights(int(z))
	_compile_flat_buffers()
	fresh = true

func _compute_face_planes(face: MeshInstance3D) -> PackedVector3Array:
	var raw: PackedVector3Array = face.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var skin := PackedVector3Array()
	skin.resize(raw.size())
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for i in raw.size():
		var lv := _head_rest_inv * raw[i]
		skin[i] = lv
		lo = lo.min(lv)
		hi = hi.max(lv)
	_face_center_local = (lo + hi) * 0.5 + Vector3(0.0, 0.020, 0.0)
	var r := clampf((hi.x - lo.x) * 0.51, 0.074, 0.084)
	_head_sph_center = Vector3(0.5 * (lo.x + hi.x), hi.y - r * 1.07, lo.z + r - 0.001)
	_head_sph_r = r
	_head_radius = r
	_has_head_sphere = true
	return skin

func _support_along(skin: PackedVector3Array, n: Vector3) -> float:
	var plane := -INF
	for pt in skin:
		plane = maxf(plane, pt.dot(n))
	return plane

func _local_face_support(skin: PackedVector3Array, pt: Vector3, n: Vector3, radius: float = 0.045) -> float:
	var r2 := radius * radius
	var plane := -INF
	var found := false
	for fv in skin:
		if fv.distance_squared_to(pt) <= r2:
			plane = maxf(plane, fv.dot(n))
			found = true
	if found:
		return plane
	var nearest: Array[Vector2] = []
	for fv in skin:
		nearest.append(Vector2(fv.distance_squared_to(pt), fv.dot(n)))
	nearest.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var take := mini(8, nearest.size())
	for k in take:
		plane = maxf(plane, nearest[k].y)
	return plane if take > 0 else -10.0

func _natural_key(name: String) -> int:
	var digits := ""
	for i in range(name.length() - 1, -1, -1):
		var c := name[i]
		if c >= "0" and c <= "9":
			digits = c + digits
		else:
			break
	return digits.to_int() if digits != "" else 0

func _find_chain_bones(prefix: String) -> Array[int]:
	var found: Array[int] = []
	for b in rig.get_bone_count():
		if rig.get_bone_name(b).begins_with(prefix):
			found.append(b)
	found.sort_custom(func(a: int, b: int) -> bool:
		var na := _natural_key(rig.get_bone_name(a))
		var nb := _natural_key(rig.get_bone_name(b))
		if na != nb:
			return na < nb
		return rig.get_bone_name(a) < rig.get_bone_name(b)
	)
	return found

static func _sample_polyline(pts: Array[Vector3], cum_s: Array[float], target_s: float) -> Vector3:
	if pts.is_empty():
		return Vector3.ZERO
	if target_s <= 0.0 or pts.size() == 1:
		return pts[0]
	var total: float = cum_s[-1]
	if target_s >= total:
		return pts[-1]
	for i in range(1, pts.size()):
		var s1: float = cum_s[i]
		if target_s <= s1:
			var s0: float = cum_s[i - 1]
			var seg := maxf(1e-6, s1 - s0)
			return pts[i - 1].lerp(pts[i], clampf((target_s - s0) / seg, 0.0, 1.0))
	return pts[-1]

func _sample_rail(ids: Array, u: float) -> Vector3:
	var n := ids.size()
	if n == 0:
		return Vector3.ZERO
	if n == 1:
		return p_pos[int(ids[0])]
	var f := clampf(u, 0.0, 1.0) * float(n - 1)
	var i0 := clampi(int(floorf(f)), 0, n - 2)
	return p_pos[int(ids[i0])].lerp(p_pos[int(ids[i0 + 1])], f - float(i0))

func _sample_rail_rest(ids: Array, u: float) -> Vector3:
	var n := ids.size()
	if n == 0:
		return Vector3.ZERO
	if n == 1:
		return p_rest[int(ids[0])]
	var f := clampf(u, 0.0, 1.0) * float(n - 1)
	var i0 := clampi(int(floorf(f)), 0, n - 2)
	return p_rest[int(ids[i0])].lerp(p_rest[int(ids[i0 + 1])], f - float(i0))

static func _make_ribbon_basis(s_raw: Vector3, t_dir: Vector3, fallback_n: Vector3) -> Basis:
	var t := t_dir.normalized()
	if t.is_zero_approx():
		t = Vector3.DOWN
	var n := s_raw.cross(t).normalized()
	if n.is_zero_approx():
		n = fallback_n.normalized()
		if n.is_zero_approx():
			n = Vector3.BACK
	var s := t.cross(n).normalized()
	return Basis(s, t, n)

func _add_particle(p: Vector3, skin: PackedVector3Array, row: int, rows: int, max_tip_range: float, zone: int, sheet: int, strand_id: int) -> int:
	var n := (p - _face_center_local).normalized()
	if n.is_zero_approx():
		n = Vector3.BACK
	var base_clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)
	var local_sup := _local_face_support(skin, p, n, 0.045)
	var sup := minf(local_sup, p.dot(n) - base_clearance)
	var t := float(row) / float(maxi(rows - 1, 1))
	var max_d := 0.0 if row == 0 else max_tip_range * pow(t, 1.05 if zone == Zone.FRONT_BANG else 0.85)
	var im := 0.0 if row == 0 else (0.65 + 0.55 * t)
	if zone == Zone.SIDE_HAIR:
		im = 0.0 if row == 0 else lerpf(0.20, 0.62, t)
		max_d = 0.0 if row == 0 else max_tip_range * pow(t, 0.95)
	elif zone == Zone.FRONT_BANG:
		im = 0.0 if row == 0 else lerpf(0.22, 1.05, t)
	elif zone == Zone.PONYTAIL:
		im = 0.0 if row == 0 else (0.14 if row == 1 else lerpf(0.50, 1.15, t))
		max_d = 0.0 if row == 0 else (0.012 if row == 1 else max_tip_range * pow(t, 1.55))
	var idx := p_pos.size()
	p_pos.append(p)
	p_prev.append(p)
	p_rest.append(p)
	p_norm.append(n)
	p_support.append(sup)
	p_inv_mass.append(im)
	p_max_dist.append(max_d)
	var base_s := 1.0 if row == 0 else pow(1.0 - t, 1.35)
	p_base_max_dist.append(max_d)
	p_sheet.append(sheet)
	p_row.append(row)
	p_strand_id.append(strand_id)
	p_zone.append(zone)
	p_vtx_stiff.append(base_s)
	p_base_vtx_stiff.append(base_s)
	p_anchor_bone.append(-1)
	p_anchor_local.append(Vector3.ZERO)
	p_anchor_norm_local.append(Vector3.BACK)
	p_front_allow_back.append(0.0)
	p_front_max_fwd.append(0.0)
	p_force_lock.append(0)
	p_t.append(t)
	p_alpha_restore.append(0.0)
	p_alpha_wind.append(1.0)
	p_tail_slot.append(-1)
	p_layer_gain.append(1.0)
	return idx

func _add_2col_card_strand(prefix: String, sheet: int, bone_indices: Array[int], skin: PackedVector3Array, max_tip_range: float, zone: int, rows: int, card_width: float, tip_override: Vector3 = Vector3(INF, INF, INF)) -> int:
	if bone_indices.is_empty():
		return -1
	var rest_locals: Array[Transform3D] = []
	var bone_pts: Array[Vector3] = []
	for bi in bone_indices:
		var rl := _head_rest_inv * rig.get_bone_global_rest(bi)
		rest_locals.append(rl)
		bone_pts.append(rl.origin)
	if tip_override.is_finite():
		bone_pts.append(tip_override)
	elif bone_pts.size() >= 2:
		var tip_dir := (bone_pts[-1] - bone_pts[-2]).normalized()
		var seg_len := clampf(bone_pts[-2].distance_to(bone_pts[-1]), 0.015, 0.035)
		bone_pts.append(bone_pts[-1] + tip_dir * seg_len)
	else:
		bone_pts.append(bone_pts[-1] + Vector3.DOWN * 0.025)

	# Arc-length parameterization of original bone polyline.
	var cum_s: Array[float] = [0.0]
	for k in range(1, bone_pts.size()):
		cum_s.append(cum_s[k - 1] + bone_pts[k - 1].distance_to(bone_pts[k]))
	var total_len := maxf(1e-4, cum_s[-1])
	var bone_u: Array[float] = []
	for s in cum_s:
		bone_u.append(s / total_len)

	# Keep card centerline flush to the actual modeling-card bone polyline (zero nose-tip pushout!).
	var row_cnt := maxi(2, rows)
	var centers: Array[Vector3] = []
	for r in row_cnt:
		centers.append(_sample_polyline(bone_pts, cum_s, (float(r) / float(row_cnt - 1)) * total_len))

	for _eq in 2:
		var cs: Array[float] = [0.0]
		for r in range(1, row_cnt):
			cs.append(cs[r - 1] + centers[r - 1].distance_to(centers[r]))
		var clen := maxf(1e-4, cs[-1])
		var eq_c: Array[Vector3] = []
		for r in row_cnt:
			eq_c.append(_sample_polyline(centers, cs, (float(r) / float(row_cnt - 1)) * clen))
		centers = eq_c

	# Parallel-transport lateral ribbon axis S[r] so every card is flat & untwisted.
	var tangents: Array[Vector3] = []
	for r in row_cnt:
		var t_vec: Vector3
		if r == 0:
			t_vec = centers[1] - centers[0]
		elif r == row_cnt - 1:
			t_vec = centers[-1] - centers[-2]
		else:
			t_vec = centers[r + 1] - centers[r - 1]
		t_vec = t_vec.normalized()
		if t_vec.is_zero_approx():
			t_vec = Vector3.DOWN
		tangents.append(t_vec)

	var out_ref := (centers[0] - _face_center_local).normalized()
	if out_ref.is_zero_approx() or absf(out_ref.dot(tangents[0])) > 0.94:
		out_ref = Vector3.BACK
	var s_axis := out_ref.cross(tangents[0]).normalized()
	if s_axis.is_zero_approx():
		s_axis = Vector3.RIGHT
	var sides: Array[Vector3] = [s_axis]
	for r in range(1, row_cnt):
		var q_pt := Quaternion(tangents[r - 1], tangents[r])
		var s_next := (q_pt * sides[r - 1])
		s_next = (s_next - tangents[r] * s_next.dot(tangents[r])).normalized()
		if s_next.is_zero_approx():
			s_next = sides[r - 1]
		sides.append(s_next)

	var st_id := strands.size()
	var hw := card_width * 0.5
	var left_ids: Array[int] = []
	var right_ids: Array[int] = []
	for r in row_cnt:
		var pl := centers[r] - sides[r] * hw
		var pr := centers[r] + sides[r] * hw
		left_ids.append(_add_particle(pl, skin, r, row_cnt, max_tip_range, zone, sheet, st_id))
		right_ids.append(_add_particle(pr, skin, r, row_cnt, max_tip_range, zone, sheet, st_id))

	# Structural vertical (kind=0), horizontal rung width (kind=1), quad diagonal shear (kind=2), bend & stretch.
	var anchor_l := left_ids[0]
	var anchor_r := right_ids[0]
	var cum_l := 0.0
	var cum_r := 0.0
	var seg_lens: Array[float] = []
	for r in range(1, row_cnt):
		var la := left_ids[r - 1]
		var lb := left_ids[r]
		var ra := right_ids[r - 1]
		var rb := right_ids[r]
		var dl := p_rest[la].distance_to(p_rest[lb])
		var dr := p_rest[ra].distance_to(p_rest[rb])
		seg_lens.append(0.5 * (dl + dr))
		cum_l += dl
		cum_r += dr
		# Vertical structural rails
		standard_links.append({"a": la, "b": lb, "len": dl, "kind": 0, "lateral": false})
		standard_links.append({"a": ra, "b": rb, "len": dr, "kind": 0, "lateral": false})
		# Horizontal width rung (keeps rectangular width uniform)
		var dw := p_rest[lb].distance_to(p_rest[rb])
		standard_links.append({"a": lb, "b": rb, "len": dw, "kind": 1, "lateral": false})
		# Internal quad diagonal shear springs (resists parallelogram skew)
		standard_links.append({"a": la, "b": rb, "len": p_rest[la].distance_to(p_rest[rb]), "kind": 2, "lateral": true})
		standard_links.append({"a": ra, "b": lb, "len": p_rest[ra].distance_to(p_rest[lb]), "kind": 2, "lateral": true})
		# Stretch tethers from root edge
		stretch_links.append({"anchor": anchor_l, "idx": lb, "max_len": cum_l * 1.08})
		stretch_links.append({"anchor": anchor_r, "idx": rb, "max_len": cum_r * 1.08})
		# Skip-one bend springs on both rails
		if r >= 2:
			bend_links.append({"a": left_ids[r - 2], "b": lb, "len": p_rest[left_ids[r - 2]].distance_to(p_rest[lb])})
			bend_links.append({"a": right_ids[r - 2], "b": rb, "len": p_rest[right_ids[r - 2]].distance_to(p_rest[rb])})
		# Quad primitive [L[r-1], R[r-1], R[r], L[r]]
		sim_quads.append({"a": la, "b": ra, "c": rb, "d": lb, "zone": zone})

	# Precompute rest frames and exact rest offsets from p_rest rails for 0.000mm rest-pose drift.
	var rest_frames: Array[Basis] = []
	var bone_rest_offsets: Array[Vector3] = []
	var rest_dirs: Array[Vector3] = []
	for k in bone_indices.size():
		var u0 := bone_u[k]
		var u1 := bone_u[k + 1]
		var l0 := _sample_rail_rest(left_ids, u0)
		var r0 := _sample_rail_rest(right_ids, u0)
		var l1 := _sample_rail_rest(left_ids, u1)
		var r1 := _sample_rail_rest(right_ids, u1)
		var c0 := 0.5 * (l0 + r0)
		var c1 := 0.5 * (l1 + r1)
		var rt := (c1 - c0).normalized()
		var rs := (r0 - l0).normalized()
		var rf := _make_ribbon_basis(rs, rt, Vector3.BACK)
		rest_frames.append(rf)
		bone_rest_offsets.append(rest_locals[k].origin - c0)
		rest_dirs.append(rt)

	var all_p: Array[int] = []
	all_p.append_array(left_ids)
	all_p.append_array(right_ids)
	strands.append({
		"name": prefix,
		"sheet": sheet,
		"zone": zone,
		"rows": row_cnt,
		"cols": 2,
		"left_ids": left_ids,
		"right_ids": right_ids,
		"particles": all_p,
		"bones": bone_indices,
		"bone_u": bone_u,
		"rest_locals": rest_locals,
		"rest_frames": rest_frames,
		"bone_rest_offsets": bone_rest_offsets,
		"rest_dirs": rest_dirs,
		"seg_lens": seg_lens,
		"root_bone_idx": bone_indices[0],
		"root_bone_origin": bone_pts[0],
	})
	_total_bones += bone_indices.size()
	return st_id

func _couple_cards_row_matched(strand_indices: Array[int], max_dist: float) -> void:
	var seen := {}
	for i in strand_indices.size():
		var sa: Dictionary = strands[strand_indices[i]]
		var la: Array = sa.left_ids
		var ra: Array = sa.right_ids
		var rows_a: int = int(sa.rows)
		for j in range(i + 1, strand_indices.size()):
			var sb: Dictionary = strands[strand_indices[j]]
			var lb: Array = sb.left_ids
			var rb: Array = sb.right_ids
			var rows := mini(rows_a, int(sb.rows))
			for r in range(1, rows):
				var best_a := -1
				var best_b := -1
				var best_d := max_dist
				for pa_v in [la[r], ra[r]]:
					var pa := int(pa_v)
					for pb_v in [lb[r], rb[r]]:
						var pb := int(pb_v)
						var d := p_rest[pa].distance_to(p_rest[pb])
						if d < best_d:
							best_d = d
							best_a = pa
							best_b = pb
				if best_a >= 0 and best_b >= 0:
					var key := Vector2i(mini(best_a, best_b), maxi(best_a, best_b))
					if not seen.has(key):
						seen[key] = true
						standard_links.append({"a": best_a, "b": best_b, "len": best_d, "kind": 3, "lateral": true})

func _cache_body_bones() -> void:
	_neck_bone = rig.find_bone("Bip001-Neck")
	_chest_bone = rig.find_bone("Bip001-Spine2")
	if _chest_bone < 0:
		_chest_bone = rig.find_bone("Bip001-Spine1")
	_spine_bone = rig.find_bone("Bip001-Spine")
	if _spine_bone < 0:
		_spine_bone = rig.find_bone("Bip001-Spine1")
	_pelvis_bone = rig.find_bone("Bip001-Pelvis")
	_l_uarm_bone = rig.find_bone("Bip001-L-UpperArm")
	_l_farm_bone = rig.find_bone("Bip001-L-Forearm")
	_l_hand_bone = rig.find_bone("Bip001-L-Hand")
	_r_uarm_bone = rig.find_bone("Bip001-R-UpperArm")
	_r_farm_bone = rig.find_bone("Bip001-R-Forearm")
	_r_hand_bone = rig.find_bone("Bip001-R-Hand")
	_l_thigh_bone = rig.find_bone("Bip001-L-Thigh")
	_l_calf_bone = rig.find_bone("Bip001-L-Calf")
	_l_foot_bone = rig.find_bone("Bip001-L-Foot")
	_r_thigh_bone = rig.find_bone("Bip001-R-Thigh")
	_r_calf_bone = rig.find_bone("Bip001-R-Calf")
	_r_foot_bone = rig.find_bone("Bip001-R-Foot")

func _compute_body_collider_rest() -> void:
	_torso_box_bones.clear()
	_torso_box_local_xf.clear()
	_torso_box_half.clear()
	_chest_sph_local.clear()
	if _chest_bone >= 0:
		var sp2_rest := rig.get_bone_global_rest(_chest_bone)
		var sp2_inv := sp2_rest.affine_inverse()
		var b0_w := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-16.0)), Vector3(0.0, sp2_rest.origin.y + 0.030, sp2_rest.origin.z - 0.004))
		_torso_box_bones.append(_chest_bone)
		_torso_box_local_xf.append(sp2_inv * b0_w)
		_torso_box_half.append(Vector3(0.104, 0.098, 0.068))
		for sx in [1.0, -1.0]:
			_chest_sph_local.append(sp2_inv * Vector3(sx * 0.055, sp2_rest.origin.y + 0.022, sp2_rest.origin.z + 0.064))
	if _spine_bone >= 0:
		var sp_rest := rig.get_bone_global_rest(_spine_bone)
		var b1_w := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(27.0)), Vector3(0.0, sp_rest.origin.y - 0.006, sp_rest.origin.z - 0.014))
		_torso_box_bones.append(_spine_bone)
		_torso_box_local_xf.append(sp_rest.affine_inverse() * b1_w)
		_torso_box_half.append(Vector3(0.094, 0.098, 0.074))

	_thigh_off_a.clear(); _thigh_off_b.clear()
	var leg_idx := 0
	for pair in [[_l_thigh_bone, _l_calf_bone], [_r_thigh_bone, _r_calf_bone]]:
		var tb := int(pair[0]); var cb := int(pair[1])
		var sx := 1.0 if leg_idx == 0 else -1.0
		if tb >= 0 and cb >= 0:
			_thigh_off_a.append(rig.get_bone_global_rest(tb).basis.inverse() * Vector3(-sx * 0.014, -0.008, -0.042))
			_thigh_off_b.append(rig.get_bone_global_rest(cb).basis.inverse() * Vector3(-sx * 0.009, 0.0, 0.002))
		else:
			_thigh_off_a.append(Vector3.ZERO); _thigh_off_b.append(Vector3.ZERO)
		leg_idx += 1

	_calf_off_a.clear(); _calf_off_b.clear()
	for pair in [[_l_calf_bone, _l_foot_bone], [_r_calf_bone, _r_foot_bone]]:
		var cb := int(pair[0]); var fb := int(pair[1])
		if cb >= 0 and fb >= 0:
			_calf_off_a.append(rig.get_bone_global_rest(cb).basis.inverse() * Vector3(0.0, 0.0, -0.014))
			_calf_off_b.append(rig.get_bone_global_rest(fb).basis.inverse() * Vector3(0.0, 0.0, -0.004))
		else:
			_calf_off_a.append(Vector3.ZERO); _calf_off_b.append(Vector3.ZERO)

	# Pre-allocate flat collider buffers (2 torso OBBs, 2 chest spheres, 9 tapered capsules: 4 arm + 4 leg + 1 neck).
	_rbox_xf.resize(2); _rbox_inv.resize(2); _rbox_half.resize(2)
	_hbox_xf.resize(2); _hbox_inv.resize(2); _hbox_half.resize(2)
	_rchest_c.resize(2); _hchest_c.resize(2)
	_rcap_a.resize(9); _rcap_b.resize(9); _rcap_ab.resize(9); _rcap_inv_l2.resize(9)
	_rcap_ra.resize(9); _rcap_rb.resize(9); _rcap_dr.resize(9)
	_hcap_a.resize(9); _hcap_b.resize(9); _hcap_ab.resize(9); _hcap_inv_l2.resize(9)
	_hcap_ra.resize(9); _hcap_rb.resize(9); _hcap_dr.resize(9)

static func _push_sphere(pt: Vector3, c: Vector3, radius: float) -> Vector3:
	var d := pt - c
	var l := d.length()
	if l < radius and l > 0.0001:
		return c + (d / l) * radius
	return pt

static func _push_tapered_capsule(pt: Vector3, a: Vector3, ab: Vector3, inv_l2: float, ra: float, dr: float, pad: float) -> Vector3:
	var t := clampf((pt - a).dot(ab) * inv_l2, 0.0, 1.0)
	var cp := a + ab * t
	var r := ra + dr * t + pad
	var d := pt - cp
	var l2 := d.length_squared()
	if l2 < r * r and l2 > 1e-8:
		return cp + d * (r / sqrt(l2))
	return pt

static func _push_obb(pt: Vector3, xf: Transform3D, xf_inv: Transform3D, half: Vector3, pad: float) -> Vector3:
	var lp := xf_inv * pt
	var ex := half.x + pad
	var ey := half.y + pad
	var ez := half.z + pad
	if absf(lp.x) >= ex or absf(lp.y) >= ey or absf(lp.z) >= ez:
		return pt
	var dx := ex - absf(lp.x)
	var dy := ey - absf(lp.y)
	var dz := ez - absf(lp.z)
	if dz <= dx and dz <= dy:
		lp.z = -ez if lp.z <= 0.005 else ez
	elif dx <= dy:
		lp.x = -ex if lp.x < 0.0 else ex
	else:
		lp.y = -ey if lp.y < 0.0 else ey
	return xf * lp

static func _closest_seg_seg(p1: Vector3, q1: Vector3, p2: Vector3, q2: Vector3) -> Vector2:
	var d1 := q1 - p1
	var d2 := q2 - p2
	var r := p1 - p2
	var a := d1.dot(d1)
	var e := d2.dot(d2)
	var f := d2.dot(r)
	var s := 0.0
	var t := 0.0
	if a <= 1e-8 and e <= 1e-8:
		return Vector2.ZERO
	if a <= 1e-8:
		t = clampf(f / e, 0.0, 1.0)
	else:
		var c := d1.dot(r)
		if e <= 1e-8:
			s = clampf(-c / a, 0.0, 1.0)
		else:
			var b := d1.dot(d2)
			var denom := a * e - b * b
			if denom > 1e-8:
				s = clampf((b * f - c * e) / denom, 0.0, 1.0)
			t = (b * s + f) / e
			if t < 0.0:
				t = 0.0
				s = clampf(-c / a, 0.0, 1.0)
			elif t > 1.0:
				t = 1.0
				s = clampf((b - c) / a, 0.0, 1.0)
	return Vector2(s, t)

func _add_wing_particle(p: Vector3, n_dir: Vector3, row: int, rows: int, max_tip_range: float, sheet: int, strand_id: int, anchor_idx: int, anchor_inv: Transform3D, locked_force: bool) -> int:
	var t := float(row) / float(maxi(rows - 1, 1))
	var max_d := 0.0 if (row == 0 or locked_force) else max_tip_range * pow(t, 1.15)
	var base_s := 1.0 if (row == 0 or locked_force) else pow(1.0 - t, 1.20)
	var im := 0.0 if (row == 0 or locked_force) else lerpf(0.28, 1.18, t)
	var idx := p_pos.size()
	p_pos.append(p)
	p_prev.append(p)
	p_rest.append(p)
	p_norm.append(n_dir)
	p_support.append(-10.0)
	p_inv_mass.append(im)
	p_max_dist.append(max_d)
	p_base_max_dist.append(0.0 if row == 0 else max_tip_range * pow(t, 1.15))
	p_sheet.append(sheet)
	p_row.append(row)
	p_strand_id.append(strand_id)
	p_zone.append(Zone.ARM_WING)
	p_vtx_stiff.append(base_s)
	p_base_vtx_stiff.append(base_s)
	p_t.append(t)
	p_alpha_restore.append(0.0)
	p_alpha_wind.append(0.0 if (row == 0 or locked_force) else lerpf(0.20, 1.0, t))
	p_tail_slot.append(-1)
	p_layer_gain.append(1.0)
	p_anchor_bone.append(anchor_idx)
	p_anchor_local.append(anchor_inv * p)
	p_anchor_norm_local.append(Vector3.BACK)
	p_front_allow_back.append(0.0)
	p_front_max_fwd.append(0.0)
	p_force_lock.append(1 if locked_force else 0)
	return idx

func _add_wing_sheet(spec: Dictionary, in_start_k: int, out_start_k: int) -> int:
	var col_in: Array[Vector3] = spec.col_in
	var col_mid: Array[Vector3] = spec.col_mid
	var col_out: Array[Vector3] = spec.col_out
	var in_bones: Array = spec.in_bones
	var out_bones: Array = spec.out_bones
	var anchor_idx: int = int(spec.anchor_bone)
	var side_s := str(spec.side)
	var row_cnt := col_in.size()
	if row_cnt < 2 or anchor_idx < 0:
		return -1
	var anchor_inv := rig.get_bone_global_rest(anchor_idx).affine_inverse()
	var sheet_id := 3 if side_s == "L" else 4
	var st_id := strands.size()
	var mid_lock_k := mini(in_start_k, out_start_k)
	var in_ids: Array[int] = []
	var mid_ids: Array[int] = []
	var out_ids: Array[int] = []
	for r in row_cnt:
		var t_vec := (col_mid[mini(r + 1, row_cnt - 1)] - col_mid[maxi(r - 1, 0)]).normalized()
		var s_vec := (col_out[r] - col_in[r]).normalized()
		var n_vec := s_vec.cross(t_vec).normalized()
		if n_vec.is_zero_approx():
			n_vec = Vector3.BACK
		in_ids.append(_add_wing_particle(col_in[r], n_vec, r, row_cnt, 0.30, sheet_id, st_id, anchor_idx, anchor_inv, r > 0 and r <= in_start_k))
		mid_ids.append(_add_wing_particle(col_mid[r], n_vec, r, row_cnt, 0.30, sheet_id, st_id, anchor_idx, anchor_inv, r > 0 and r <= mid_lock_k))
		out_ids.append(_add_wing_particle(col_out[r], n_vec, r, row_cnt, 0.30, sheet_id, st_id, anchor_idx, anchor_inv, r > 0 and r <= out_start_k))

	var cum_in := 0.0; var cum_mid := 0.0; var cum_out := 0.0
	for r in range(1, row_cnt):
		var a0 := in_ids[r - 1]; var b0 := in_ids[r]
		var a1 := mid_ids[r - 1]; var b1 := mid_ids[r]
		var a2 := out_ids[r - 1]; var b2 := out_ids[r]
		var d0 := p_rest[a0].distance_to(p_rest[b0])
		var d1 := p_rest[a1].distance_to(p_rest[b1])
		var d2 := p_rest[a2].distance_to(p_rest[b2])
		cum_in += d0; cum_mid += d1; cum_out += d2
		standard_links.append({"a": a0, "b": b0, "len": d0, "kind": 0, "lateral": false})
		standard_links.append({"a": a1, "b": b1, "len": d1, "kind": 0, "lateral": false})
		standard_links.append({"a": a2, "b": b2, "len": d2, "kind": 0, "lateral": false})
		standard_links.append({"a": b0, "b": b1, "len": p_rest[b0].distance_to(p_rest[b1]), "kind": 1, "lateral": false})
		standard_links.append({"a": b1, "b": b2, "len": p_rest[b1].distance_to(p_rest[b2]), "kind": 1, "lateral": false})
		standard_links.append({"a": a0, "b": b1, "len": p_rest[a0].distance_to(p_rest[b1]), "kind": 2, "lateral": true})
		standard_links.append({"a": a1, "b": b0, "len": p_rest[a1].distance_to(p_rest[b0]), "kind": 2, "lateral": true})
		standard_links.append({"a": a1, "b": b2, "len": p_rest[a1].distance_to(p_rest[b2]), "kind": 2, "lateral": true})
		standard_links.append({"a": a2, "b": b1, "len": p_rest[a2].distance_to(p_rest[b1]), "kind": 2, "lateral": true})
		stretch_links.append({"anchor": in_ids[0], "idx": b0, "max_len": cum_in * 1.08})
		stretch_links.append({"anchor": mid_ids[0], "idx": b1, "max_len": cum_mid * 1.08})
		stretch_links.append({"anchor": out_ids[0], "idx": b2, "max_len": cum_out * 1.08})
		if r >= 2:
			bend_links.append({"a": in_ids[r - 2], "b": b0, "len": p_rest[in_ids[r - 2]].distance_to(p_rest[b0])})
			bend_links.append({"a": mid_ids[r - 2], "b": b1, "len": p_rest[mid_ids[r - 2]].distance_to(p_rest[b1])})
			bend_links.append({"a": out_ids[r - 2], "b": b2, "len": p_rest[out_ids[r - 2]].distance_to(p_rest[b2])})
		bend_links.append({"a": b0, "b": b2, "len": p_rest[b0].distance_to(p_rest[b2])})
		sim_quads.append({"a": a0, "b": a1, "c": b1, "d": b0, "zone": Zone.ARM_WING})
		sim_quads.append({"a": a1, "b": a2, "c": b2, "d": b1, "zone": Zone.ARM_WING})

	var bone_maps: Array[Dictionary] = []
	var all_bones: Array[int] = []
	for mdef in [
		{"l": in_ids, "r": mid_ids, "bones": in_bones},
		{"l": mid_ids, "r": out_ids, "bones": out_bones},
	]:
		var l_arr: Array[int] = mdef.l
		var r_arr: Array[int] = mdef.r
		var b_arr: Array = mdef.bones
		var rlocs: Array[Transform3D] = []
		var rframes: Array[Basis] = []
		var roffs: Array[Vector3] = []
		var bone_u: Array[float] = []
		var bcnt := b_arr.size()
		for k in range(bcnt + 1):
			bone_u.append(float(k) / float(maxi(1, bcnt)))
		for k in bcnt:
			var bi := int(b_arr[k])
			var g_rest := rig.get_bone_global_rest(bi)
			rlocs.append(g_rest)
			var l0 := _sample_rail_rest(l_arr, bone_u[k])
			var r0 := _sample_rail_rest(r_arr, bone_u[k])
			var l1 := _sample_rail_rest(l_arr, bone_u[k + 1])
			var r1 := _sample_rail_rest(r_arr, bone_u[k + 1])
			var c0 := 0.5 * (l0 + r0)
			var c1 := 0.5 * (l1 + r1)
			var rf := _make_ribbon_basis((r0 - l0).normalized(), (c1 - c0).normalized(), Vector3.BACK)
			rframes.append(rf)
			roffs.append(g_rest.origin - c0)
			all_bones.append(bi)
		bone_maps.append({
			"left_ids": l_arr,
			"right_ids": r_arr,
			"bones": b_arr.duplicate(),
			"bone_u": bone_u,
			"rest_locals": rlocs,
			"rest_frames": rframes,
			"bone_rest_offsets": roffs,
		})
	var all_p: Array[int] = []
	all_p.append_array(in_ids)
	all_p.append_array(mid_ids)
	all_p.append_array(out_ids)
	strands.append({
		"name": "EzWing_" + side_s,
		"side": side_s,
		"sheet": sheet_id,
		"zone": Zone.ARM_WING,
		"is_wing": true,
		"anchor_bone": anchor_idx,
		"rows": row_cnt,
		"cols": 3,
		"left_ids": in_ids,
		"right_ids": out_ids,
		"col_in_ids": in_ids,
		"col_mid_ids": mid_ids,
		"col_out_ids": out_ids,
		"particles": all_p,
		"bones": all_bones,
		"bone_maps": bone_maps,
		"root_bone_idx": int(in_bones[in_start_k]),
		"root_bone_origin": rig.get_bone_global_rest(int(in_bones[in_start_k])).origin,
	})
	_total_bones += all_bones.size()
	_wing_bone_cnt += all_bones.size()
	return st_id

func _add_front_cloth_particle(p: Vector3, n_dir: Vector3, row: int, rows: int, max_tip_range: float, zone_id: int, sheet: int, strand_id: int, anchor_idx: int, anchor_inv: Transform3D, allow_back: float, max_fwd: float, locked_force: bool) -> int:
	var t := float(row) / float(maxi(rows - 1, 1))
	var pow_k := 1.15 if zone_id == Zone.NECKTIE else 1.35
	var max_d := 0.0 if (row == 0 or locked_force) else max_tip_range * pow(t, pow_k)
	var base_s := 1.0 if (row == 0 or locked_force) else pow(1.0 - t, 1.15 if zone_id == Zone.NECKTIE else 1.05)
	var im := 0.0 if (row == 0 or locked_force) else (lerpf(0.26, 1.05, t) if zone_id == Zone.NECKTIE else lerpf(0.18, 0.72, t))
	var idx := p_pos.size()
	p_pos.append(p)
	p_prev.append(p)
	p_rest.append(p)
	p_norm.append(n_dir)
	p_support.append(-10.0)
	p_inv_mass.append(im)
	p_max_dist.append(max_d)
	p_base_max_dist.append(0.0 if row == 0 else max_tip_range * pow(t, pow_k))
	p_sheet.append(sheet)
	p_row.append(row)
	p_strand_id.append(strand_id)
	p_zone.append(zone_id)
	p_vtx_stiff.append(base_s)
	p_base_vtx_stiff.append(base_s)
	p_t.append(t)
	p_alpha_restore.append(0.0)
	p_alpha_wind.append(0.0 if (row == 0 or locked_force) else (lerpf(0.18, 1.0, t) if zone_id == Zone.NECKTIE else lerpf(0.15, 0.85, t)))
	p_tail_slot.append(-1)
	p_layer_gain.append(1.0)
	p_anchor_bone.append(anchor_idx)
	p_anchor_local.append(anchor_inv * p)
	var n_loc := (anchor_inv.basis * n_dir).normalized()
	p_anchor_norm_local.append(Vector3.BACK if n_loc.is_zero_approx() else n_loc)
	p_front_allow_back.append(allow_back)
	p_front_max_fwd.append(max_fwd)
	p_force_lock.append(1 if locked_force else 0)
	return idx

func _add_front_cloth_card(spec: Dictionary, zone_id: int, start_k: int, sheet_id: int) -> int:
	var l_pts: Array = spec.get("left_pts", [])
	var r_pts: Array = spec.get("right_pts", [])
	var b_arr: Array = spec.get("bones", [])
	var row_anchors: Array = spec.get("row_anchors", [])
	var allow_arr: Array = spec.get("allow_back", [])
	var max_fwd := float(spec.get("max_fwd", 0.24 if zone_id == Zone.NECKTIE else 0.036))
	var side_s := str(spec.get("side", "C"))
	var row_cnt := l_pts.size()
	if row_cnt < 2 or r_pts.size() != row_cnt or b_arr.size() < 2 or row_anchors.size() < row_cnt:
		return -1
	var max_tip_range := 0.18 if zone_id == Zone.NECKTIE else 0.042
	var st_id := strands.size()
	var l_ids: Array[int] = []
	var r_ids: Array[int] = []
	for r in row_cnt:
		var lp: Vector3 = l_pts[r]
		var rp: Vector3 = r_pts[r]
		var c_prev: Vector3 = 0.5 * ((l_pts[maxi(r - 1, 0)] as Vector3) + (r_pts[maxi(r - 1, 0)] as Vector3))
		var c_next: Vector3 = 0.5 * ((l_pts[mini(r + 1, row_cnt - 1)] as Vector3) + (r_pts[mini(r + 1, row_cnt - 1)] as Vector3))
		var t_vec := (c_next - c_prev).normalized()
		var s_vec := (rp - lp).normalized()
		var n_vec := s_vec.cross(t_vec).normalized()
		if n_vec.is_zero_approx():
			n_vec = Vector3.BACK
		if n_vec.z < 0.0:
			n_vec = -n_vec
		var anc_b := int(row_anchors[r])
		var anc_inv := rig.get_bone_global_rest(anc_b).affine_inverse()
		var ab_val := float(allow_arr[r]) if r < allow_arr.size() else 0.002
		var locked_f := (r > 0 and r <= start_k)
		l_ids.append(_add_front_cloth_particle(lp, n_vec, r, row_cnt, max_tip_range, zone_id, sheet_id, st_id, anc_b, anc_inv, ab_val, max_fwd, locked_f))
		r_ids.append(_add_front_cloth_particle(rp, n_vec, r, row_cnt, max_tip_range, zone_id, sheet_id, st_id, anc_b, anc_inv, ab_val, max_fwd, locked_f))
	var cum_l := 0.0; var cum_r := 0.0
	for r in range(1, row_cnt):
		var a0 := l_ids[r - 1]; var b0 := l_ids[r]
		var a1 := r_ids[r - 1]; var b1 := r_ids[r]
		var dl := p_rest[a0].distance_to(p_rest[b0])
		var dr := p_rest[a1].distance_to(p_rest[b1])
		cum_l += dl; cum_r += dr
		standard_links.append({"a": a0, "b": b0, "len": dl, "kind": 0, "lateral": false})
		standard_links.append({"a": a1, "b": b1, "len": dr, "kind": 0, "lateral": false})
		standard_links.append({"a": b0, "b": b1, "len": p_rest[b0].distance_to(p_rest[b1]), "kind": 1, "lateral": false})
		standard_links.append({"a": a0, "b": b1, "len": p_rest[a0].distance_to(p_rest[b1]), "kind": 2, "lateral": true})
		standard_links.append({"a": a1, "b": b0, "len": p_rest[a1].distance_to(p_rest[b0]), "kind": 2, "lateral": true})
		stretch_links.append({"anchor": l_ids[0], "idx": b0, "max_len": cum_l * 1.06})
		stretch_links.append({"anchor": r_ids[0], "idx": b1, "max_len": cum_r * 1.06})
		if r >= 2:
			bend_links.append({"a": l_ids[r - 2], "b": b0, "len": p_rest[l_ids[r - 2]].distance_to(p_rest[b0])})
			bend_links.append({"a": r_ids[r - 2], "b": b1, "len": p_rest[r_ids[r - 2]].distance_to(p_rest[b1])})
		sim_quads.append({"a": a0, "b": a1, "c": b1, "d": b0, "zone": zone_id})
	var bcnt := b_arr.size()
	var bone_u: Array[float] = []
	for k in range(bcnt + 1):
		bone_u.append(float(k) / float(maxi(1, bcnt)))
	var rlocs: Array[Transform3D] = []
	var rframes: Array[Basis] = []
	var roffs: Array[Vector3] = []
	var all_bones: Array[int] = []
	for k in bcnt:
		var bi := int(b_arr[k])
		var g_rest := rig.get_bone_global_rest(bi)
		rlocs.append(g_rest)
		var l0 := _sample_rail_rest(l_ids, bone_u[k])
		var r0 := _sample_rail_rest(r_ids, bone_u[k])
		var l1 := _sample_rail_rest(l_ids, bone_u[k + 1])
		var r1 := _sample_rail_rest(r_ids, bone_u[k + 1])
		var c0 := 0.5 * (l0 + r0)
		var c1 := 0.5 * (l1 + r1)
		var rf := _make_ribbon_basis((r0 - l0).normalized(), (c1 - c0).normalized(), Vector3.BACK)
		rframes.append(rf)
		roffs.append(g_rest.origin - c0)
		all_bones.append(bi)
	var all_p: Array[int] = []
	all_p.append_array(l_ids)
	all_p.append_array(r_ids)
	strands.append({
		"name": str(spec.get("name", "EzFront_")),
		"side": side_s,
		"sheet": sheet_id,
		"zone": zone_id,
		"is_wing": true,
		"is_front_cloth": true,
		"rows": row_cnt,
		"cols": 2,
		"left_ids": l_ids,
		"right_ids": r_ids,
		"particles": all_p,
		"bones": all_bones,
		"bone_maps": [{
			"left_ids": l_ids,
			"right_ids": r_ids,
			"bones": all_bones.duplicate(),
			"bone_u": bone_u,
			"rest_locals": rlocs,
			"rest_frames": rframes,
			"bone_rest_offsets": roffs,
		}],
		"root_bone_idx": int(b_arr[clampi(start_k, 0, b_arr.size() - 1)]),
		"root_bone_origin": rig.get_bone_global_rest(int(b_arr[clampi(start_k, 0, b_arr.size() - 1)])).origin,
	})
	_total_bones += all_bones.size()
	if zone_id == Zone.NECKTIE:
		_tie_bone_cnt += all_bones.size()
	else:
		_flap_bone_cnt += all_bones.size()
	return st_id

static func _clamp_dir_cone(dir: Vector3, ref_dir: Vector3, max_rad: float) -> Vector3:
	if dir.is_zero_approx() or ref_dir.is_zero_approx():
		return ref_dir.normalized()
	var dn := dir.normalized()
	var rn := ref_dir.normalized()
	var dot_v := clampf(dn.dot(rn), -1.0, 1.0)
	var ang := acos(dot_v)
	if ang <= max_rad or ang < 1e-5:
		return dn
	var q := Quaternion(rn, dn)
	return (Quaternion.IDENTITY.slerp(q, max_rad / ang) * rn).normalized()

func _sample_alpha_to_rail(ids: Array, alpha_pts: PackedVector3Array, alpha_vals: PackedFloat32Array, set_bang_mass: bool) -> void:
	var cnt := ids.size()
	var prev_s := 1.0
	for r in cnt:
		var pid := int(ids[r])
		var s_val := 1.0
		if r > 0:
			if _vtx_alpha_sampled:
				var pt := p_rest[pid]
				var w_sum := 0.0
				var a_sum := 0.0
				for vi in alpha_pts.size():
					var d2 := pt.distance_squared_to(alpha_pts[vi])
					if d2 <= 0.000784: # 0.028m^2
						var w := 1.0 / maxf(0.000004, d2)
						w_sum += w
						a_sum += alpha_vals[vi] * w
				if w_sum > 0.0:
					s_val = a_sum / w_sum
				else:
					var nearest: Array[Vector2] = []
					for vi in alpha_pts.size():
						nearest.append(Vector2(pt.distance_squared_to(alpha_pts[vi]), alpha_vals[vi]))
					nearest.sort_custom(func(x: Vector2, y: Vector2) -> bool: return x.x < y.x)
					var kw := 0.0
					var ka := 0.0
					for ni in mini(10, nearest.size()):
						var w := 1.0 / maxf(0.000004, nearest[ni].x)
						kw += w
						ka += nearest[ni].y * w
					s_val = ka / kw if kw > 0.0 else pow(1.0 - float(r) / float(maxi(cnt - 1, 1)), 1.35)
			else:
				s_val = pow(1.0 - float(r) / float(maxi(cnt - 1, 1)), 1.35)
			s_val = clampf(minf(s_val, prev_s), 0.0, 1.0)
		prev_s = s_val
		p_vtx_stiff[pid] = s_val
		p_base_vtx_stiff[pid] = s_val
		if set_bang_mass:
			p_inv_mass[pid] = 0.0 if r == 0 else lerpf(1.05, 0.20, s_val)

func setup_eve(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D, bangs_mesh: MeshInstance3D = null, wing_specs: Array[Dictionary] = [], hair_rig_meta: Dictionary = {}) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	_cache_body_bones()
	_compute_body_collider_rest()
	source_label = "eve"
	var skin := _compute_face_planes(face)
	_setup_skin = skin
	_setup_wing_specs = wing_specs
	_setup_front_cloth = hair_rig_meta.get("front_cloth", {}) if hair_rig_meta.get("front_cloth", {}) is Dictionary else {}
	_setup_hair_rig_meta = hair_rig_meta.duplicate(true)
	_zone_chain_specs = {Zone.FRONT_BANG: [], Zone.SIDE_HAIR: [], Zone.PONYTAIL: []}
	if not wing_specs.is_empty():
		_zone_chain_specs[Zone.ARM_WING] = []
	if _setup_front_cloth.has("tie") and not (_setup_front_cloth.tie as Dictionary).is_empty():
		_zone_chain_specs[Zone.NECKTIE] = []
	if _setup_front_cloth.has("flaps") and not (_setup_front_cloth.flaps as Array).is_empty():
		_zone_chain_specs[Zone.FRONT_FLAP] = []

	var bang_meta_by_pref: Dictionary = {}
	for bs in hair_rig_meta.get("bang_specs", []):
		bang_meta_by_pref[str(bs.prefix)] = bs
	var side_meta_by_pref: Dictionary = {}
	for ss in hair_rig_meta.get("side_specs", []):
		side_meta_by_pref[str(ss.prefix)] = ss
	var tail_tips_map: Dictionary = hair_rig_meta.get("tail_tips", {}) if hair_rig_meta.get("tail_tips", {}) is Dictionary else {}

	# Sheet 0: 16 layered Front Bang 2-column quad cards (8 cols x In/Out, 4 rows each = 48q, 48b).
	var front_bang_strands: Array[int] = []
	for prefix in EVE_FRONT_BANG_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			var bm: Dictionary = bang_meta_by_pref.get(prefix, {})
			var is_out: bool = ("_Out_" in str(prefix)) or str(bm.get("layer", "out")) == "out"
			var cw := float(bm.get("card_width", 0.012))
			var tip_ov: Vector3 = (_head_rest_inv * (bm.tip_pos as Vector3)) if bm.has("tip_pos") else Vector3(INF, INF, INF)
			var mtr := 0.16 if is_out else 0.11
			_zone_chain_specs[Zone.FRONT_BANG].append({"prefix": prefix, "sheet": 0, "all_bones": bones.duplicate(), "max_tip_range": mtr, "rows": 4, "card_width": cw, "tip_override": tip_ov, "layer": "out" if is_out else "in", "col_idx": int(bm.get("col_idx", front_bang_strands.size()))})
			var b_sid := _add_2col_card_strand(prefix, 0, bones, skin, mtr, Zone.FRONT_BANG, 4, cw, tip_ov)
			front_bang_strands.append(b_sid)
			_bang_layers[b_sid] = "out" if is_out else "in"
			_bang_cols[b_sid] = int(bm.get("col_idx", front_bang_strands.size() - 1))
	_bang_strand_ids = front_bang_strands.duplicate()
	if front_bang_strands.size() >= 2:
		if front_bang_strands.size() > 8:
			_register_anti_clump_group(front_bang_strands, 1, 0.45, 0.004, 0.010)
		else:
			_register_anti_clump_group(front_bang_strands, 1, 0.68, 0.014, 0.026)

	# Sheet 1: 2 small Ear-Wisp / Sideburn cards (EzHair_EarR_, EzHair_EarL_, 3 rows each = 4q, 4b).
	var side_strands: Array[int] = []
	for sprefix in EVE_SIDE_HAIR_PREFIXES:
		var sbones := _find_chain_bones(sprefix)
		if sbones.size() >= 2:
			var sm: Dictionary = side_meta_by_pref.get(sprefix, {})
			var scw := float(sm.get("card_width", 0.010))
			var stip_ov: Vector3 = (_head_rest_inv * (sm.tip_pos as Vector3)) if sm.has("tip_pos") else Vector3(INF, INF, INF)
			_zone_chain_specs[Zone.SIDE_HAIR].append({"prefix": sprefix, "sheet": 1, "all_bones": sbones.duplicate(), "max_tip_range": 0.028, "rows": 3, "card_width": scw, "tip_override": stip_ov})
			side_strands.append(_add_2col_card_strand(sprefix, 1, sbones, skin, 0.028, Zone.SIDE_HAIR, 3, scw, stip_ov))
	_side_strand_ids = side_strands.duplicate()

	# Sample baked root-to-tip vertex alpha stiffness (COLOR_0.a) independently onto Front Bangs & Side Hair.
	var alpha_pts := PackedVector3Array()
	var alpha_vals := PackedFloat32Array()
	var min_sa := 1.0
	var max_sa := 0.0
	if bangs_mesh and bangs_mesh.mesh:
		for si in bangs_mesh.mesh.get_surface_count():
			var arrays := bangs_mesh.mesh.surface_get_arrays(si)
			if arrays.size() <= Mesh.ARRAY_COLOR:
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var cols_v: Variant = arrays[Mesh.ARRAY_COLOR]
			if not (cols_v is PackedColorArray):
				continue
			var cols: PackedColorArray = cols_v
			if cols.size() != verts.size():
				continue
			for vi in verts.size():
				var a := clampf(cols[vi].a, 0.0, 1.0)
				alpha_pts.append(_head_rest_inv * verts[vi])
				alpha_vals.append(a)
				min_sa = minf(min_sa, a)
				max_sa = maxf(max_sa, a)
	if alpha_pts.size() > 0 and (max_sa - min_sa) > 0.15:
		_vtx_alpha_sampled = true
	_setup_alpha_pts = alpha_pts
	_setup_alpha_vals = alpha_vals

	var root_sum := 0.0
	var tip_sum := 0.0
	var fb_cnt := 0
	for st_idx in front_bang_strands:
		var st: Dictionary = strands[st_idx]
		_sample_alpha_to_rail(st.left_ids, alpha_pts, alpha_vals, true)
		_sample_alpha_to_rail(st.right_ids, alpha_pts, alpha_vals, true)
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		root_sum += 0.5 * (p_vtx_stiff[int(l_ids[0])] + p_vtx_stiff[int(r_ids[0])])
		tip_sum += 0.5 * (p_vtx_stiff[int(l_ids[-1])] + p_vtx_stiff[int(r_ids[-1])])
		fb_cnt += 1
	for st_idx in side_strands:
		var st: Dictionary = strands[st_idx]
		_sample_alpha_to_rail(st.left_ids, alpha_pts, alpha_vals, false)
		_sample_alpha_to_rail(st.right_ids, alpha_pts, alpha_vals, false)

	# Cache rigid hair-tie anchor bone (Ab-TL-HairB01) and lock it out of simulation chains.
	_tail_tie_bone = rig.find_bone("Ab-TL-HairB01")
	if _tail_tie_bone >= 0:
		_tail_tie_rest = _head_rest_inv * rig.get_bone_global_rest(_tail_tie_bone)

	# Sheet 2: 15 independent Ponytail 2-column uniform quad cards (8 rows each = 105q, 106b).
	var tail_strands: Array[int] = []
	for tprefix in EVE_TAIL_PREFIXES:
		var tbones := _find_chain_bones(tprefix)
		if tprefix == "Ab-TL-HairB" and _tail_tie_bone >= 0:
			tbones.erase(_tail_tie_bone)
		if tbones.size() >= 2:
			var ttip_ov: Vector3 = (_head_rest_inv * (tail_tips_map[tprefix] as Vector3)) if tail_tips_map.has(tprefix) else Vector3(INF, INF, INF)
			_zone_chain_specs[Zone.PONYTAIL].append({"prefix": tprefix, "sheet": 2, "all_bones": tbones.duplicate(), "max_tip_range": 0.26, "rows": 8, "card_width": 0.016, "tip_override": ttip_ov})
			tail_strands.append(_add_2col_card_strand(tprefix, 2, tbones, skin, 0.26, Zone.PONYTAIL, 8, 0.016, ttip_ov))
	_tail_strand_ids = tail_strands.duplicate()
	if tail_strands.size() >= 2:
		_register_anti_clump_group(tail_strands, 2, 0.65, 0.012, 0.020, 0.04, 0.20, true)

	var wing_strands: Array[int] = []
	for wspec in wing_specs:
		var sk := str(wspec.side)
		_zone_chain_specs[Zone.ARM_WING].append({"prefix": "EzWing_" + sk + "_In_", "all_bones": (wspec.in_bones as Array).duplicate()})
		_zone_chain_specs[Zone.ARM_WING].append({"prefix": "EzWing_" + sk + "_Out_", "all_bones": (wspec.out_bones as Array).duplicate()})
		var wsid := _add_wing_sheet(wspec, 0, 0)
		if wsid >= 0:
			wing_strands.append(wsid)
	_wing_strand_ids = wing_strands.duplicate()

	var tie_strands: Array[int] = []
	if _zone_chain_specs.has(Zone.NECKTIE):
		var tspec: Dictionary = _setup_front_cloth.tie
		_zone_chain_specs[Zone.NECKTIE].append({"prefix": str(tspec.get("name", "EzTie_")), "all_bones": (tspec.bones as Array).duplicate()})
		var tsid := _add_front_cloth_card(tspec, Zone.NECKTIE, 0, 5)
		if tsid >= 0:
			tie_strands.append(tsid)
	_tie_strand_ids = tie_strands.duplicate()

	var flap_strands: Array[int] = []
	if _zone_chain_specs.has(Zone.FRONT_FLAP):
		for fspec_v in _setup_front_cloth.flaps:
			var fspec: Dictionary = fspec_v
			_zone_chain_specs[Zone.FRONT_FLAP].append({"prefix": str(fspec.get("name", "EzFlap_")), "all_bones": (fspec.bones as Array).duplicate()})
			var fsid := _add_front_cloth_card(fspec, Zone.FRONT_FLAP, 0, 6)
			if fsid >= 0:
				flap_strands.append(fsid)
	_flap_strand_ids = flap_strands.duplicate()

	for z in _zone_chain_specs:
		part_params[z]["root_bones"] = _zone_default_root_bones(z)
		recompute_zone_alpha_weights(z)
	_compile_flat_buffers()
	_build_live_colliders(_head_rest_inv)
	var qs := quad_quality_stats()
	var bva_str := "%.2f->%.2f" % [root_sum / maxf(1.0, float(fb_cnt)), tip_sum / maxf(1.0, float(fb_cnt))]
	print("EZCLOTH eve particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " wing_bones=", _wing_bone_cnt, " tie_bones=", _tie_bone_cnt, " flap_bones=", _flap_bone_cnt, " strands=", strands.size(), " tail_chains=", tail_strands.size(), " quads=", qs.quad_count, " min_cols=", qs.min_cols, " dy_err=", snappedf(float(qs.max_dy_err), 0.001), " corner_deg=", snappedf(float(qs.avg_corner_deg), 0.1), " inter_links=", inter_chain_link_count(), " bang_vtx_alpha=", bva_str, " sampled=", _vtx_alpha_sampled)

func setup_tachy(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	_cache_body_bones()
	_compute_body_collider_rest()
	source_label = "tachy"
	var skin := _compute_face_planes(face)
	_setup_skin = skin
	_zone_chain_specs = {Zone.TACHY_HAIR: []}

	var tach_strands: Array[int] = []
	for prefix in TACHY_HAIR_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			_zone_chain_specs[Zone.TACHY_HAIR].append({"prefix": prefix, "sheet": 0, "all_bones": bones.duplicate(), "max_tip_range": 0.22, "rows": 5, "card_width": 0.028})
			tach_strands.append(_add_2col_card_strand(prefix, 0, bones, skin, 0.22, Zone.TACHY_HAIR, 5, 0.028))
	_tachy_strand_ids = tach_strands.duplicate()
	if tach_strands.size() >= 2:
		_register_anti_clump_group(tach_strands, 1, 0.68, 0.018, 0.036, 0.0, 0.0, false)
	part_params[Zone.TACHY_HAIR]["root_bones"] = _zone_default_root_bones(Zone.TACHY_HAIR)
	recompute_zone_alpha_weights(Zone.TACHY_HAIR)
	_compile_flat_buffers()
	_build_live_colliders(_head_rest_inv)
	var qs := quad_quality_stats()
	print("EZCLOTH tachy particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " strands=", strands.size(), " quads=", qs.quad_count, " min_cols=", qs.min_cols, " dy_err=", snappedf(float(qs.max_dy_err), 0.001), " corner_deg=", snappedf(float(qs.avg_corner_deg), 0.1), " inter_links=", inter_chain_link_count())

func _compile_flat_buffers() -> void:
	_sl_cnt = standard_links.size()
	_sl_a.resize(_sl_cnt); _sl_b.resize(_sl_cnt); _sl_kind.resize(_sl_cnt); _sl_len.resize(_sl_cnt)
	for k in _sl_cnt:
		var lk: Dictionary = standard_links[k]
		_sl_a[k] = int(lk.a)
		_sl_b[k] = int(lk.b)
		_sl_kind[k] = int(lk.kind)
		_sl_len[k] = float(lk.len)
	_bl_cnt = bend_links.size()
	_bl_a.resize(_bl_cnt); _bl_b.resize(_bl_cnt); _bl_len.resize(_bl_cnt)
	for k in _bl_cnt:
		var bl: Dictionary = bend_links[k]
		_bl_a[k] = int(bl.a)
		_bl_b[k] = int(bl.b)
		_bl_len[k] = float(bl.len)
	_tl_cnt = stretch_links.size()
	_tl_anchor.resize(_tl_cnt); _tl_idx.resize(_tl_cnt); _tl_max_len.resize(_tl_cnt)
	for k in _tl_cnt:
		var tl: Dictionary = stretch_links[k]
		_tl_anchor[k] = int(tl.anchor)
		_tl_idx[k] = int(tl.idx)
		_tl_max_len[k] = float(tl.max_len)
	p_tail_slot.resize(p_pos.size())
	p_layer_gain.resize(p_pos.size())
	for i in p_pos.size():
		p_tail_slot[i] = _tail_strand_ids.find(p_strand_id[i]) if p_zone[i] == Zone.PONYTAIL else -1
		if p_zone[i] == Zone.FRONT_BANG:
			var bl := str(_bang_layers.get(p_strand_id[i], "out"))
			p_layer_gain[i] = 1.14 if bl == "out" else 0.82
		else:
			p_layer_gain[i] = 1.0
	_hair_p_end = p_pos.size()
	for i in p_pos.size():
		if _is_rig_space_zone(p_zone[i]):
			_hair_p_end = i
			break
	_tail_seg_a.clear(); _tail_seg_b.clear()
	for sid in _tail_strand_ids:
		var st_t: Dictionary = strands[sid]
		for rail_v in [st_t.left_ids, st_t.right_ids]:
			var rail: Array = rail_v
			for r in range(1, rail.size() - 1):
				_tail_seg_a.append(int(rail[r]))
				_tail_seg_b.append(int(rail[r + 1]))
	_tail_seg_cnt = _tail_seg_a.size()
	_wing_starts.clear(); _wing_ends.clear(); _wing_anchors.clear(); _wing_skip_uarm.clear()
	for sid in _wing_strand_ids:
		var st_w: Dictionary = strands[sid]
		var pts_w: Array = st_w.particles
		if pts_w.is_empty():
			continue
		var p_first := int(pts_w[0])
		var p_last := int(pts_w[-1])
		_wing_starts.append(p_first)
		_wing_ends.append(p_last + 1)
		_wing_anchors.append(int(st_w.anchor_bone))
		_wing_skip_uarm.append(0 if str(st_w.side) == "L" else 2)
	_wing_cnt = _wing_starts.size()
	_front_starts.clear(); _front_ends.clear(); _front_zones.clear(); _front_sides.clear()
	for fsid_list in [_tie_strand_ids, _flap_strand_ids]:
		for fsid in fsid_list:
			var st_f: Dictionary = strands[fsid]
			var pts_f: Array = st_f.particles
			if pts_f.is_empty():
				continue
			_front_starts.append(int(pts_f[0]))
			_front_ends.append(int(pts_f[-1]) + 1)
			_front_zones.append(int(st_f.zone))
			var s_tag := str(st_f.side)
			_front_sides.append(1 if s_tag == "L" else (-1 if s_tag == "R" else 0))
	_front_cnt = _front_starts.size()
	p_live_norm.resize(p_pos.size())
	for i in p_pos.size():
		p_live_norm[i] = p_norm[i]
	_p_head_r_rest.resize(p_pos.size())
	for i in p_pos.size():
		if _has_head_sphere and not _is_rig_space_zone(p_zone[i]):
			_p_head_r_rest[i] = p_rest[i].distance_to(_head_sph_center) - 0.002
		else:
			_p_head_r_rest[i] = 0.0
	recompute_spring_curves()
	_sim_cache_dirty = true
	# 넥타이/앞 플랩 플랫 버퍼 구성 후 네이티브 EzClothSolver + LayeredSpring 솔버를 초기화한다.
	_collect_necktie_native_ids()
	_tie_native_dirty = true
	if use_native_necktie and not _tie_p_ids.is_empty():
		_rebuild_native_necktie()

	_bone_idx.clear(); _bone_l0a.clear(); _bone_l0b.clear(); _bone_r0a.clear(); _bone_r0b.clear()
	_bone_l1a.clear(); _bone_l1b.clear(); _bone_r1a.clear(); _bone_r1b.clear()
	_bone_f0.clear(); _bone_f1.clear(); _bone_rf.clear(); _bone_rloc_b.clear(); _bone_roff.clear(); _bone_is_wing.clear()
	for st in strands:
		var maps: Array = st.bone_maps if st.has("bone_maps") else [st]
		var is_w := 1 if bool(st.get("is_wing", false)) else 0
		for bm_v in maps:
			var bm: Dictionary = bm_v
			var l_ids: Array = bm.left_ids
			var r_ids: Array = bm.right_ids
			var n := l_ids.size()
			if n < 2:
				continue
			var bones: Array = bm.bones
			var bone_u: Array = bm.bone_u
			var rloc: Array = bm.rest_locals
			var rframes: Array = bm.rest_frames
			var roffs: Array = bm.bone_rest_offsets
			for k in bones.size():
				var f0 := clampf(float(bone_u[k]), 0.0, 1.0) * float(n - 1)
				var i0 := clampi(int(floorf(f0)), 0, n - 2)
				var f1 := clampf(float(bone_u[k + 1]), 0.0, 1.0) * float(n - 1)
				var i1 := clampi(int(floorf(f1)), 0, n - 2)
				_bone_idx.append(int(bones[k]))
				_bone_l0a.append(int(l_ids[i0])); _bone_l0b.append(int(l_ids[i0 + 1]))
				_bone_r0a.append(int(r_ids[i0])); _bone_r0b.append(int(r_ids[i0 + 1]))
				_bone_f0.append(f0 - float(i0))
				_bone_l1a.append(int(l_ids[i1])); _bone_l1b.append(int(l_ids[i1 + 1]))
				_bone_r1a.append(int(r_ids[i1])); _bone_r1b.append(int(r_ids[i1 + 1]))
				_bone_f1.append(f1 - float(i1))
				_bone_rf.append(rframes[k] as Basis)
				_bone_rloc_b.append((rloc[k] as Transform3D).basis)
				_bone_roff.append(roffs[k] as Vector3)
				_bone_is_wing.append(is_w)
	_bone_cnt = _bone_idx.size()
	_cloth_bone_set.clear()
	for bi in _bone_idx:
		_cloth_bone_set[bi] = true
	if _tail_tie_bone >= 0:
		_cloth_bone_set[_tail_tie_bone] = true
	if rig:
		for b in rig.get_bone_count():
			var bn := rig.get_bone_name(b)
			if bn.begins_with("EzHair_") or bn.begins_with("EzTail_") or bn.begins_with("EzWing_") or bn.begins_with("EzBang_") or bn.begins_with("EzTie_") or bn.begins_with("EzFlap_") or bn.begins_with("Ab-TL-HairB"):
				_cloth_bone_set[b] = true
	_cached_quad_stats = _compute_quad_quality_stats()

func _register_anti_clump_group(s_ids: Array[int], start_row: int, ratio: float, min_d: float, max_d: float, max_rel_base := 0.0, max_rel_tip := 0.0, is_tail := false) -> void:
	var rung_map := {}
	var rung_l := PackedInt32Array()
	var rung_r := PackedInt32Array()
	var rung_rest_c := PackedVector3Array()
	var pa_r := PackedInt32Array()
	var pb_r := PackedInt32Array()
	var sep_arr := PackedFloat32Array()
	var sep_sq_arr := PackedFloat32Array()
	var max_rel_arr := PackedFloat32Array()
	var max_rel_sq_arr := PackedFloat32Array()
	var dir_arr := PackedVector3Array()
	var grp_zone: int = int(strands[s_ids[0]].zone) if not s_ids.is_empty() else Zone.PONYTAIL
	for i in s_ids.size():
		var sa: Dictionary = strands[s_ids[i]]
		var la: Array = sa.left_ids
		var ra: Array = sa.right_ids
		for j in range(i + 1, s_ids.size()):
			var sb: Dictionary = strands[s_ids[j]]
			var lb: Array = sb.left_ids
			var rb: Array = sb.right_ids
			var rows := mini(int(sa.rows), int(sb.rows))
			for r in range(start_row, rows):
				var la_i := int(la[r])
				var ra_i := int(ra[r])
				var lb_i := int(lb[r])
				var rb_i := int(rb[r])
				var ka := Vector2i(i, r)
				var ua: int
				if rung_map.has(ka):
					ua = int(rung_map[ka])
				else:
					ua = rung_l.size()
					rung_map[ka] = ua
					rung_l.append(la_i)
					rung_r.append(ra_i)
					rung_rest_c.append(0.5 * (p_rest[la_i] + p_rest[ra_i]))
				var kb := Vector2i(j, r)
				var ub: int
				if rung_map.has(kb):
					ub = int(rung_map[kb])
				else:
					ub = rung_l.size()
					rung_map[kb] = ub
					rung_l.append(lb_i)
					rung_r.append(rb_i)
					rung_rest_c.append(0.5 * (p_rest[lb_i] + p_rest[rb_i]))
				var diff := rung_rest_c[ub] - rung_rest_c[ua]
				var rest_d := diff.length()
				if grp_zone == Zone.FRONT_BANG and s_ids.size() > 8 and rest_d > 0.035:
					continue
				var sep := clampf(rest_d * ratio, min_d, max_d)
				var frac := float(r) / float(maxi(rows - 1, 1))
				var max_rel := lerpf(max_rel_base, max_rel_tip, frac) if max_rel_tip > 0.0 else 0.0
				var dir := (diff / rest_d) if rest_d > 0.0005 else Vector3(1.0 if (j % 2 == 0) else -1.0, 0.0, 0.15).normalized()
				pa_r.append(ua)
				pb_r.append(ub)
				sep_arr.append(sep)
				sep_sq_arr.append(sep * sep)
				max_rel_arr.append(max_rel)
				max_rel_sq_arr.append(max_rel * max_rel)
				dir_arr.append(dir)
	if not pa_r.is_empty():
		var rcnt := rung_l.size()
		if _sep_rung_c.size() < rcnt:
			_sep_rung_c.resize(rcnt)
			_sep_rung_d.resize(rcnt)
		_chain_groups.append({
			"zone": grp_zone,
			"is_tail": is_tail,
			"count": pa_r.size(),
			"rung_cnt": rcnt,
			"has_antisplay": max_rel_tip > 0.0,
			"rung_l": rung_l,
			"rung_r": rung_r,
			"rung_rest_c": rung_rest_c,
			"pa_r": pa_r,
			"pb_r": pb_r,
			"sep": sep_arr,
			"sep_sq": sep_sq_arr,
			"max_rel": max_rel_arr,
			"max_rel_sq": max_rel_sq_arr,
			"dir": dir_arr,
		})

func _separate_chain_groups(include_antisplay := true, reps := 2) -> void:
	for grp in _chain_groups:
		if _z_enabled[int(grp.zone)] <= 0.5:
			continue
		var is_tail: bool = bool(grp.get("is_tail", false))
		var splay_scale := _z_splay if is_tail else 1.0
		var clump_scale := _z_clump if is_tail else 1.0
		var do_splay: bool = include_antisplay and bool(grp.has_antisplay) and splay_scale > 0.01
		var do_clump: bool = clump_scale > 0.01
		if not do_splay and not do_clump:
			continue
		var cnt: int = int(grp.count)
		var rcnt: int = int(grp.rung_cnt)
		var rl: PackedInt32Array = grp.rung_l
		var rr: PackedInt32Array = grp.rung_r
		var pa_r: PackedInt32Array = grp.pa_r
		var pb_r: PackedInt32Array = grp.pb_r
		if _sep_rung_c.size() < rcnt:
			_sep_rung_c.resize(rcnt)
			_sep_rung_d.resize(rcnt)
		# Pass A: relative-displacement anti-splay using precomputed rung centers.
		if do_splay:
			var rrest: PackedVector3Array = grp.rung_rest_c
			for u in rcnt:
				var cu := 0.5 * (p_pos[rl[u]] + p_pos[rr[u]])
				_sep_rung_c[u] = cu
				_sep_rung_d[u] = cu - rrest[u]
			var max_rel_arr: PackedFloat32Array = grp.max_rel
			var max_rel_sq_arr: PackedFloat32Array = grp.max_rel_sq
			var sp_gain := clampf(0.42 * splay_scale, 0.0, 0.85)
			for k in cnt:
				var mr_sq: float = max_rel_sq_arr[k]
				if mr_sq <= 0.0:
					continue
				var ua := pa_r[k]
				var ub := pb_r[k]
				var rel := _sep_rung_d[ub] - _sep_rung_d[ua]
				var rlen_sq := rel.length_squared()
				if rlen_sq > mr_sq and rlen_sq > 0.00000025:
					var rlen := sqrt(rlen_sq)
					var pull := rel * (((rlen - max_rel_arr[k]) * sp_gain) / rlen)
					var la := rl[ua]; var ra := rr[ua]
					var lb := rl[ub]; var rb := rr[ub]
					if p_inv_mass[la] > 0.0: p_pos[la] += pull
					if p_inv_mass[ra] > 0.0: p_pos[ra] += pull
					if p_inv_mass[lb] > 0.0: p_pos[lb] -= pull
					if p_inv_mass[rb] > 0.0: p_pos[rb] -= pull
					var ca_n := 0.5 * (p_pos[la] + p_pos[ra])
					var cb_n := 0.5 * (p_pos[lb] + p_pos[rb])
					_sep_rung_c[ua] = ca_n
					_sep_rung_c[ub] = cb_n
					_sep_rung_d[ua] = ca_n - rrest[ua]
					_sep_rung_d[ub] = cb_n - rrest[ub]
		# Pass B: iterative minimum-distance anti-clump repulsion using precomputed rung centers.
		if do_clump:
			if not do_splay:
				for u in rcnt:
					_sep_rung_c[u] = 0.5 * (p_pos[rl[u]] + p_pos[rr[u]])
			var sep_arr: PackedFloat32Array = grp.sep
			var sep_sq_arr: PackedFloat32Array = grp.sep_sq
			var dir_arr: PackedVector3Array = grp.dir
			var cl_sq_mul := clump_scale * clump_scale
			for rep_i in reps:
				var rev := (rep_i % 2) == 1
				for step_k in cnt:
					var k := (cnt - 1 - step_k) if rev else step_k
					var ua := pa_r[k]
					var ub := pb_r[k]
					var diff := _sep_rung_c[ub] - _sep_rung_c[ua]
					var dist_sq := diff.length_squared()
					if dist_sq < sep_sq_arr[k] * cl_sq_mul:
						var dist := sqrt(dist_sq)
						var dir: Vector3 = (diff / dist) if dist > 0.0005 else dir_arr[k]
						var push := dir * ((sep_arr[k] * clump_scale - dist) * 0.50)
						var la := rl[ua]; var ra := rr[ua]
						var lb := rl[ub]; var rb := rr[ub]
						if p_inv_mass[la] > 0.0: p_pos[la] -= push
						if p_inv_mass[ra] > 0.0: p_pos[ra] -= push
						if p_inv_mass[lb] > 0.0: p_pos[lb] += push
						if p_inv_mass[rb] > 0.0: p_pos[rb] += push
						_sep_rung_c[ua] = 0.5 * (p_pos[la] + p_pos[ra])
						_sep_rung_c[ub] = 0.5 * (p_pos[lb] + p_pos[rb])

func set_heatmap(active: bool, mode: String = "alpha", curve: Dictionary = {}) -> void:
	show_stiff_overlay = active
	heatmap_mode = mode if mode != "" else "alpha"
	heatmap_curve = sanitize_spring_curve(curve, DEFAULT_SPRING_CURVE) if not curve.is_empty() else {}

func _heatmap_value(i: int) -> float:
	if heatmap_mode == "alpha" or heatmap_mode == "":
		return clampf(p_vtx_stiff[i], 0.0, 1.0)
	if heatmap_mode in ["standard", "stretch", "bend", "local_range"]:
		var cv: Dictionary = (part_params.get(p_zone[i], {}) as Dictionary).get(heatmap_mode + "_curve", DEFAULT_SPRING_CURVE)
		return eval_spring_curve(p_t[i], cv)
	if not heatmap_curve.is_empty():
		return eval_spring_curve(p_t[i], heatmap_curve)
	return clampf(p_vtx_stiff[i], 0.0, 1.0)

static func _heatmap_color(v: float, a: float = 1.0) -> Color:
	var s := clampf(v, 0.0, 1.0)
	var c: Color
	if s >= 0.96:
		c = Color("ff5f6d")
	elif s >= 0.5:
		c = Color("ffda47").lerp(Color("ff5f6d"), (s - 0.5) / 0.46)
	else:
		c = Color("56efda").lerp(Color("ffda47"), s / 0.5)
	c.a = a
	return c

func _set_cap_slot(ci: int, ar: Vector3, br: Vector3, ra0: float, rb0: float, cs: float, head_inv: Transform3D) -> float:
	var ra := ra0 * cs
	var rb := rb0 * cs
	var abr := br - ar
	var ah := head_inv * ar
	var bh := head_inv * br
	var abh := bh - ah
	_rcap_a[ci] = ar; _rcap_b[ci] = br; _rcap_ab[ci] = abr
	_rcap_inv_l2[ci] = 1.0 / maxf(1e-8, abr.length_squared())
	_rcap_ra[ci] = ra; _rcap_rb[ci] = rb; _rcap_dr[ci] = rb - ra
	_hcap_a[ci] = ah; _hcap_b[ci] = bh; _hcap_ab[ci] = abh
	_hcap_inv_l2[ci] = 1.0 / maxf(1e-8, abh.length_squared())
	_hcap_ra[ci] = ra; _hcap_rb[ci] = rb; _hcap_dr[ci] = rb - ra
	return maxf(ra, rb)

func _build_live_colliders(head_inv: Transform3D) -> void:
	var cs := _tick_col_scale
	var mpad := _tick_max_prad + 0.025

	# 2 articulated Torso OBB boxes (upper chest/back on Spine2, lower waist/back on Spine).
	_r_torso_min = Vector3(INF, INF, INF); _r_torso_max = Vector3(-INF, -INF, -INF)
	_h_torso_min = Vector3(INF, INF, INF); _h_torso_max = Vector3(-INF, -INF, -INF)
	var bcnt := _torso_box_bones.size()
	for bi in bcnt:
		var xf_r: Transform3D = rig.get_bone_global_pose(_torso_box_bones[bi]) * _torso_box_local_xf[bi]
		var half: Vector3 = _torso_box_half[bi] * cs
		var xf_h: Transform3D = head_inv * xf_r
		_rbox_xf[bi] = xf_r; _rbox_inv[bi] = xf_r.affine_inverse(); _rbox_half[bi] = half
		_hbox_xf[bi] = xf_h; _hbox_inv[bi] = xf_h.affine_inverse(); _hbox_half[bi] = half
		var pv_b := Vector3.ONE * (half.length() + mpad)
		_r_torso_min = _r_torso_min.min(xf_r.origin - pv_b)
		_r_torso_max = _r_torso_max.max(xf_r.origin + pv_b)
		_h_torso_min = _h_torso_min.min(xf_h.origin - pv_b)
		_h_torso_max = _h_torso_max.max(xf_h.origin + pv_b)
	_box_cnt = bcnt

	# Tapered capsules written directly into preallocated slots (no shoulder/hand spheres, no closures).
	_r_larm_min = Vector3(INF, INF, INF); _r_larm_max = Vector3(-INF, -INF, -INF)
	_r_rarm_min = Vector3(INF, INF, INF); _r_rarm_max = Vector3(-INF, -INF, -INF)
	_h_larm_min = Vector3(INF, INF, INF); _h_larm_max = Vector3(-INF, -INF, -INF)
	_h_rarm_min = Vector3(INF, INF, INF); _h_rarm_max = Vector3(-INF, -INF, -INF)
	_r_leg_min = Vector3(INF, INF, INF); _r_leg_max = Vector3(-INF, -INF, -INF)
	_h_leg_min = Vector3(INF, INF, INF); _h_leg_max = Vector3(-INF, -INF, -INF)
	_h_neck_min = Vector3(INF, INF, INF); _h_neck_max = Vector3(-INF, -INF, -INF)

	var ci := 0
	var rmax := 0.0
	var pv := Vector3.ZERO
	# Left arm capsules.
	if _l_uarm_bone >= 0 and _l_farm_bone >= 0:
		var lu := rig.get_bone_global_pose(_l_uarm_bone).origin
		var lf := rig.get_bone_global_pose(_l_farm_bone).origin
		rmax = _set_cap_slot(ci, lu, lf, 0.058, 0.038, cs, head_inv)
		pv = Vector3.ONE * (rmax + mpad)
		_r_larm_min = _r_larm_min.min(lu.min(lf) - pv); _r_larm_max = _r_larm_max.max(lu.max(lf) + pv)
		_h_larm_min = _h_larm_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_larm_max = _h_larm_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
		ci += 1
		if _l_hand_bone >= 0:
			var lh := rig.get_bone_global_pose(_l_hand_bone).origin
			rmax = _set_cap_slot(ci, lf, lh, 0.038, 0.028, cs, head_inv)
			pv = Vector3.ONE * (rmax + mpad)
			_r_larm_min = _r_larm_min.min(lf.min(lh) - pv); _r_larm_max = _r_larm_max.max(lf.max(lh) + pv)
			_h_larm_min = _h_larm_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_larm_max = _h_larm_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
			ci += 1
	_larm_cap_end = ci

	# Right arm capsules.
	if _r_uarm_bone >= 0 and _r_farm_bone >= 0:
		var ru := rig.get_bone_global_pose(_r_uarm_bone).origin
		var rf := rig.get_bone_global_pose(_r_farm_bone).origin
		rmax = _set_cap_slot(ci, ru, rf, 0.058, 0.038, cs, head_inv)
		pv = Vector3.ONE * (rmax + mpad)
		_r_rarm_min = _r_rarm_min.min(ru.min(rf) - pv); _r_rarm_max = _r_rarm_max.max(ru.max(rf) + pv)
		_h_rarm_min = _h_rarm_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_rarm_max = _h_rarm_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
		ci += 1
		if _r_hand_bone >= 0:
			var rh := rig.get_bone_global_pose(_r_hand_bone).origin
			rmax = _set_cap_slot(ci, rf, rh, 0.038, 0.028, cs, head_inv)
			pv = Vector3.ONE * (rmax + mpad)
			_r_rarm_min = _r_rarm_min.min(rf.min(rh) - pv); _r_rarm_max = _r_rarm_max.max(rf.max(rh) + pv)
			_h_rarm_min = _h_rarm_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_rarm_max = _h_rarm_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
			ci += 1
	_arm_cap_cnt = ci

	# 2 Chest/Bust spheres bound to Spine2.
	_r_chest_min = Vector3(INF, INF, INF); _r_chest_max = Vector3(-INF, -INF, -INF)
	_h_chest_min = Vector3(INF, INF, INF); _h_chest_max = Vector3(-INF, -INF, -INF)
	_chest_cnt = _chest_sph_local.size() if _chest_bone >= 0 else 0
	_chest_r = _chest_sph_r0 * cs
	if _chest_cnt > 0:
		var sp2_p := rig.get_bone_global_pose(_chest_bone)
		var cpv := Vector3.ONE * (_chest_r + mpad)
		for si in _chest_cnt:
			var cr: Vector3 = sp2_p * _chest_sph_local[si]
			var ch: Vector3 = head_inv * cr
			_rchest_c[si] = cr; _hchest_c[si] = ch
			_r_chest_min = _r_chest_min.min(cr - cpv); _r_chest_max = _r_chest_max.max(cr + cpv)
			_h_chest_min = _h_chest_min.min(ch - cpv); _h_chest_max = _h_chest_max.max(ch + cpv)

	# 4 Thigh (covering glutes/hips -> knee) + Calf tapered capsules (no separate hip capsules).
	if _l_thigh_bone >= 0 and _l_calf_bone >= 0:
		var ltp := rig.get_bone_global_pose(_l_thigh_bone)
		var lcp := rig.get_bone_global_pose(_l_calf_bone)
		var la0 := ltp.origin + ltp.basis * _thigh_off_a[0]; var lb0 := lcp.origin + lcp.basis * _thigh_off_b[0]
		rmax = _set_cap_slot(ci, la0, lb0, 0.097, 0.050, cs, head_inv)
		pv = Vector3.ONE * (rmax + mpad)
		_r_leg_min = _r_leg_min.min(la0.min(lb0) - pv); _r_leg_max = _r_leg_max.max(la0.max(lb0) + pv)
		_h_leg_min = _h_leg_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_leg_max = _h_leg_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
		ci += 1
		if _l_foot_bone >= 0:
			var lfp := rig.get_bone_global_pose(_l_foot_bone)
			var lc0 := lcp.origin + lcp.basis * _calf_off_a[0]; var ld0 := lfp.origin + lfp.basis * _calf_off_b[0]
			rmax = _set_cap_slot(ci, lc0, ld0, 0.050, 0.030, cs, head_inv)
			pv = Vector3.ONE * (rmax + mpad)
			_r_leg_min = _r_leg_min.min(lc0.min(ld0) - pv); _r_leg_max = _r_leg_max.max(lc0.max(ld0) + pv)
			_h_leg_min = _h_leg_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_leg_max = _h_leg_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
			ci += 1
	if _r_thigh_bone >= 0 and _r_calf_bone >= 0:
		var rtp := rig.get_bone_global_pose(_r_thigh_bone)
		var rcp := rig.get_bone_global_pose(_r_calf_bone)
		var ra0 := rtp.origin + rtp.basis * _thigh_off_a[1]; var rb0 := rcp.origin + rcp.basis * _thigh_off_b[1]
		rmax = _set_cap_slot(ci, ra0, rb0, 0.097, 0.050, cs, head_inv)
		pv = Vector3.ONE * (rmax + mpad)
		_r_leg_min = _r_leg_min.min(ra0.min(rb0) - pv); _r_leg_max = _r_leg_max.max(ra0.max(rb0) + pv)
		_h_leg_min = _h_leg_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_leg_max = _h_leg_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
		ci += 1
		if _r_foot_bone >= 0:
			var rfp := rig.get_bone_global_pose(_r_foot_bone)
			var rc0 := rcp.origin + rcp.basis * _calf_off_a[1]; var rd0 := rfp.origin + rfp.basis * _calf_off_b[1]
			rmax = _set_cap_slot(ci, rc0, rd0, 0.050, 0.030, cs, head_inv)
			pv = Vector3.ONE * (rmax + mpad)
			_r_leg_min = _r_leg_min.min(rc0.min(rd0) - pv); _r_leg_max = _r_leg_max.max(rc0.max(rd0) + pv)
			_h_leg_min = _h_leg_min.min(_hcap_a[ci].min(_hcap_b[ci]) - pv); _h_leg_max = _h_leg_max.max(_hcap_a[ci].max(_hcap_b[ci]) + pv)
			ci += 1
	_leg_cap_cnt = ci - _arm_cap_cnt

	# 1 Neck capsule.
	_neck_cap_idx = -1
	if _neck_bone >= 0 and head_bone >= 0:
		var np := rig.get_bone_global_pose(_neck_bone).origin
		var hp := rig.get_bone_global_pose(head_bone).origin
		_neck_cap_idx = ci
		rmax = _set_cap_slot(ci, np + (hp - np) * -0.35, hp, 0.046, 0.044, cs, head_inv)
		pv = Vector3.ONE * (rmax + mpad)
		_h_neck_min = _hcap_a[ci].min(_hcap_b[ci]) - pv
		_h_neck_max = _hcap_a[ci].max(_hcap_b[ci]) + pv
		ci += 1
	_rcap_cnt = ci

	# Head sphere scaled once per tick.
	_h_head_r = _head_sph_r * cs
	_h_head_min_y = _head_sph_center.y - _h_head_r - _tick_max_prad - 0.01

func _clamp_seg_pt_bounds(pt: Vector3, idx: int, ci: int, col_pad: float, clearance: float, range_on: bool, rs: float, use_rc: bool) -> Vector3:
	var n := p_norm[idx]
	var min_plane := p_support[idx] + clearance
	if range_on:
		var lim := p_max_dist[idx] * rs
		if use_rc:
			lim *= _p_range_curve[idx]
		lim = minf(lim, 0.46)
		var off := pt - p_rest[idx]
		if off.length_squared() > lim * lim:
			var t_c := clampf((pt - _hcap_a[ci]).dot(_hcap_ab[ci]) * _hcap_inv_l2[ci], 0.0, 1.0)
			var cp := _hcap_a[ci] + _hcap_ab[ci] * t_c
			var d_cap := pt - cp
			var dl_cap := d_cap.length()
			var u := (d_cap / dl_cap) if dl_cap > 0.0001 else n
			var to_rest := p_rest[idx] - pt
			var tang := to_rest - u * to_rest.dot(u)
			if tang.length_squared() > 0.000001:
				var slide := minf(tang.length(), (off.length() - lim) * 1.5 + 0.008)
				var cand := pt + tang.normalized() * slide
				var t2 := clampf((cand - _hcap_a[ci]).dot(_hcap_ab[ci]) * _hcap_inv_l2[ci], 0.0, 1.0)
				var cp2 := _hcap_a[ci] + _hcap_ab[ci] * t2
				var cr2 := _hcap_ra[ci] + _hcap_dr[ci] * t2 + col_pad + 0.0005
				var d2 := cand - cp2
				var l2 := d2.length_squared()
				if l2 > 1e-8 and l2 < cr2 * cr2:
					cand = cp2 + d2 * (cr2 / sqrt(l2))
				pt = cand
			off = pt - p_rest[idx]
			if off.length_squared() > lim * lim:
				pt = p_rest[idx] + off.limit_length(lim)
	var proj := pt.dot(n)
	if proj < min_plane:
		pt += n * (min_plane - proj)
	return pt

func _project_ponytail_arm_segments(col_pad: float, clearance: float) -> void:
	if _tail_seg_cnt <= 0 or _arm_cap_cnt <= 0 or _z_enabled[Zone.PONYTAIL] <= 0.5:
		return
	var range_on := _all_range_on or _z_en_range[Zone.PONYTAIL] > 0.5
	var rs := _z_range_scale[Zone.PONYTAIL]
	var use_rc := _has_range_curve
	var extra_pad := col_pad + 0.0025
	# Refresh ponytail AABB from live separated positions so no segment is ever skipped.
	_tail_h_min = Vector3(INF, INF, INF)
	_tail_h_max = Vector3(-INF, -INF, -INF)
	for sid_t in _tail_strand_ids:
		var st_t: Dictionary = strands[sid_t]
		for rail_v in [st_t.left_ids, st_t.right_ids]:
			var rail: Array = rail_v
			for r in range(1, rail.size()):
				var pt_a := p_pos[int(rail[r])]
				_tail_h_min = _tail_h_min.min(pt_a)
				_tail_h_max = _tail_h_max.max(pt_a)
	var test_l: bool = _larm_cap_end > 0 and _tail_h_max.x >= _h_larm_min.x and _tail_h_min.x <= _h_larm_max.x and _tail_h_max.y >= _h_larm_min.y and _tail_h_min.y <= _h_larm_max.y and _tail_h_max.z >= _h_larm_min.z and _tail_h_min.z <= _h_larm_max.z
	var test_r: bool = _arm_cap_cnt > _larm_cap_end and _tail_h_max.x >= _h_rarm_min.x and _tail_h_min.x <= _h_rarm_max.x and _tail_h_max.y >= _h_rarm_min.y and _tail_h_min.y <= _h_rarm_max.y and _tail_h_max.z >= _h_rarm_min.z and _tail_h_min.z <= _h_rarm_max.z
	if not test_l and not test_r:
		return
	# Vertex-vs-arm pre-pass on live separated ponytail vertices (keeps vertices & segments >= 2.5mm clear).
	for sid_t in _tail_strand_ids:
		var st_t: Dictionary = strands[sid_t]
		for rail_v in [st_t.left_ids, st_t.right_ids]:
			var rail: Array = rail_v
			for r in range(1, rail.size()):
				var idx := int(rail[r])
				if p_inv_mass[idx] <= 0.0:
					continue
				var pt := p_pos[idx]
				var in_l := test_l and pt.x >= _h_larm_min.x and pt.x <= _h_larm_max.x and pt.y >= _h_larm_min.y and pt.y <= _h_larm_max.y and pt.z >= _h_larm_min.z and pt.z <= _h_larm_max.z
				var in_r := test_r and pt.x >= _h_rarm_min.x and pt.x <= _h_rarm_max.x and pt.y >= _h_rarm_min.y and pt.y <= _h_rarm_max.y and pt.z >= _h_rarm_min.z and pt.z <= _h_rarm_max.z
				if not in_l and not in_r:
					continue
				var c_start := 0 if in_l else _larm_cap_end
				var c_end := _arm_cap_cnt if in_r else _larm_cap_end
				for ci in range(c_start, c_end):
					if ci == _larm_cap_end and not in_r:
						break
					var tc := clampf((pt - _hcap_a[ci]).dot(_hcap_ab[ci]) * _hcap_inv_l2[ci], 0.0, 1.0)
					var cp := _hcap_a[ci] + _hcap_ab[ci] * tc
					var rad := _hcap_ra[ci] + _hcap_dr[ci] * tc + extra_pad
					var d := pt - cp
					var l2 := d.length_squared()
					if l2 < rad * rad:
						var dl_v := sqrt(maxf(l2, 0.0))
						var uv_v := (d / dl_v) if l2 > 1e-8 else p_norm[idx]
						var push_v := rad - dl_v
						var nv := p_norm[idx]
						var un_v := uv_v.dot(nv)
						if un_v < -0.25:
							var u_alt_v := uv_v - nv * (2.0 * un_v)
							u_alt_v = u_alt_v.normalized() if u_alt_v.length_squared() > 1e-4 else nv
							var proj_v := d.dot(u_alt_v)
							var disc_v := maxf(0.0, proj_v * proj_v - l2 + rad * rad)
							push_v = maxf(push_v, -proj_v + sqrt(disc_v))
							uv_v = u_alt_v
						pt = _clamp_seg_pt_bounds(pt + uv_v * push_v, idx, ci, col_pad, clearance, range_on, rs, use_rc)
						p_pos[idx] = pt
	for _sp in 5:
		var any_pushed := false
		for si in _tail_seg_cnt:
			var pa := _tail_seg_a[si]
			var pb := _tail_seg_b[si]
			var ima := p_inv_mass[pa]
			var imb := p_inv_mass[pb]
			if ima + imb <= 0.0:
				continue
			var p1 := p_pos[pa]
			var p2 := p_pos[pb]
			var sx0 := minf(p1.x, p2.x); var sx1 := maxf(p1.x, p2.x)
			var sy0 := minf(p1.y, p2.y); var sy1 := maxf(p1.y, p2.y)
			var sz0 := minf(p1.z, p2.z); var sz1 := maxf(p1.z, p2.z)
			var seg_l: bool = test_l and sx1 >= _h_larm_min.x and sx0 <= _h_larm_max.x and sy1 >= _h_larm_min.y and sy0 <= _h_larm_max.y and sz1 >= _h_larm_min.z and sz0 <= _h_larm_max.z
			var seg_r: bool = test_r and sx1 >= _h_rarm_min.x and sx0 <= _h_rarm_max.x and sy1 >= _h_rarm_min.y and sy0 <= _h_rarm_max.y and sz1 >= _h_rarm_min.z and sz0 <= _h_rarm_max.z
			if not seg_l and not seg_r:
				continue
			var c_start := 0 if seg_l else _larm_cap_end
			var c_end := _arm_cap_cnt if seg_r else _larm_cap_end
			for ci in range(c_start, c_end):
				if ci == _larm_cap_end and not seg_r:
					break
				var ca := _hcap_a[ci]
				var cb := _hcap_b[ci]
				var uv := _closest_seg_seg(p1, p2, ca, cb)
				var s := uv.x
				var t := uv.y
				var om := 1.0 - s
				var ps := p1 + (p2 - p1) * s
				var pc := ca + _hcap_ab[ci] * t
				var rad := _hcap_ra[ci] + _hcap_dr[ci] * t + extra_pad
				var diff := ps - pc
				var d2 := diff.length_squared()
				if d2 < rad * rad:
					any_pushed = true
					var dl := sqrt(maxf(d2, 0.0))
					var u := (diff / dl) if d2 > 1e-8 else (p_prev[pa].lerp(p_prev[pb], s) - pc).normalized()
					if u.is_zero_approx():
						u = Vector3.BACK
					var push_len := rad - dl
					var n_mid := (p_norm[pa] * om + p_norm[pb] * s).normalized()
					var un := u.dot(n_mid)
					if un < -0.25:
						var u_alt := u - n_mid * (2.0 * un)
						u_alt = u_alt.normalized() if u_alt.length_squared() > 1e-4 else n_mid
						var proj_alt := diff.dot(u_alt)
						var disc := maxf(0.0, proj_alt * proj_alt - d2 + rad * rad)
						push_len = maxf(push_len, -proj_alt + sqrt(disc))
						u = u_alt
					var denom := om * om * ima + s * s * imb
					if denom > 1e-8:
						var lam := push_len / denom
						var cap_step := push_len * 2.5
						if ima > 0.0:
							p1 += u * minf(lam * om * ima, cap_step)
							p1 = _clamp_seg_pt_bounds(p1, pa, ci, col_pad, clearance, range_on, rs, use_rc)
						if imb > 0.0:
							p2 += u * minf(lam * s * imb, cap_step)
							p2 = _clamp_seg_pt_bounds(p2, pb, ci, col_pad, clearance, range_on, rs, use_rc)
						p_pos[pa] = p1
						p_pos[pb] = p2
		if not any_pushed:
			break

func _project_wing_colliders(col_pad: float) -> void:
	if _z_enabled[Zone.ARM_WING] <= 0.5 or _wing_cnt <= 0:
		return
	var leg_end := _arm_cap_cnt + _leg_cap_cnt
	var fric := _z_friction[Zone.ARM_WING]
	var do_fric := _tick_has_fric and fric > 0.001
	var en_range := _z_en_range[Zone.ARM_WING] > 0.5
	var rs := _z_range_scale[Zone.ARM_WING]
	var use_rc := _has_range_curve
	for wi_s in _wing_cnt:
		var is_left := (_wing_skip_uarm[wi_s] == 0)
		for i in range(_wing_starts[wi_s], _wing_ends[wi_s]):
			if p_inv_mass[i] <= 0.0:
				continue
			var cur := p_pos[i]
			var before := cur if do_fric else Vector3.ZERO
			var row_i := p_row[i]
			# 2 Torso OBB boxes (inlined).
			if _box_cnt > 0 and cur.x >= _r_torso_min.x and cur.x <= _r_torso_max.x and cur.y >= _r_torso_min.y and cur.y <= _r_torso_max.y and cur.z >= _r_torso_min.z and cur.z <= _r_torso_max.z:
				for bi in _box_cnt:
					var h := _rbox_half[bi]
					var ex := h.x + col_pad; var ey := h.y + col_pad; var ez := h.z + col_pad
					var lp: Vector3 = _rbox_inv[bi] * cur
					if absf(lp.x) < ex and absf(lp.y) < ey and absf(lp.z) < ez:
						var dx := ex - absf(lp.x); var dy := ey - absf(lp.y); var dz := ez - absf(lp.z)
						if dz <= dx and dz <= dy:
							lp.z = -ez if lp.z <= 0.005 else ez
						elif dx <= dy:
							lp.x = -ex if lp.x < 0.0 else ex
						else:
							lp.y = -ey if lp.y < 0.0 else ey
						cur = _rbox_xf[bi] * lp
			# 2 Chest/Bust spheres (inlined).
			if _chest_cnt > 0 and cur.x >= _r_chest_min.x and cur.x <= _r_chest_max.x and cur.y >= _r_chest_min.y and cur.y <= _r_chest_max.y and cur.z >= _r_chest_min.z and cur.z <= _r_chest_max.z:
				var chr := _chest_r + col_pad
				var chr2 := chr * chr
				for si in _chest_cnt:
					var cd := cur - _rchest_c[si]
					var cl2 := cd.length_squared()
					if cl2 < chr2 and cl2 > 1e-8:
						cur = _rchest_c[si] + cd * (chr / sqrt(cl2))
			# 4 Thigh/Calf tapered capsules (inlined).
			if _leg_cap_cnt > 0 and cur.x >= _r_leg_min.x and cur.x <= _r_leg_max.x and cur.y >= _r_leg_min.y and cur.y <= _r_leg_max.y and cur.z >= _r_leg_min.z and cur.z <= _r_leg_max.z:
				for ci in range(_arm_cap_cnt, leg_end):
					var ab := _rcap_ab[ci]
					var tc := clampf((cur - _rcap_a[ci]).dot(ab) * _rcap_inv_l2[ci], 0.0, 1.0)
					var cp := _rcap_a[ci] + ab * tc
					var rad := _rcap_ra[ci] + _rcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			# Left arm tapered capsules (inlined; skip own upper-arm seam on row 1).
			if _larm_cap_end > 0 and cur.x >= _r_larm_min.x and cur.x <= _r_larm_max.x and cur.y >= _r_larm_min.y and cur.y <= _r_larm_max.y and cur.z >= _r_larm_min.z and cur.z <= _r_larm_max.z:
				for ci in _larm_cap_end:
					if is_left and row_i <= 1 and ci == 0:
						continue
					var ab := _rcap_ab[ci]
					var tc := clampf((cur - _rcap_a[ci]).dot(ab) * _rcap_inv_l2[ci], 0.0, 1.0)
					var cp := _rcap_a[ci] + ab * tc
					var rad := _rcap_ra[ci] + _rcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			# Right arm tapered capsules (inlined; skip own upper-arm seam on row 1).
			if _arm_cap_cnt > _larm_cap_end and cur.x >= _r_rarm_min.x and cur.x <= _r_rarm_max.x and cur.y >= _r_rarm_min.y and cur.y <= _r_rarm_max.y and cur.z >= _r_rarm_min.z and cur.z <= _r_rarm_max.z:
				for ci in range(_larm_cap_end, _arm_cap_cnt):
					if not is_left and row_i <= 1 and ci == _larm_cap_end:
						continue
					var ab := _rcap_ab[ci]
					var tc := clampf((cur - _rcap_a[ci]).dot(ab) * _rcap_inv_l2[ci], 0.0, 1.0)
					var cp := _rcap_a[ci] + ab * tc
					var rad := _rcap_ra[ci] + _rcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			if en_range:
				var lim := p_max_dist[i] * rs
				if use_rc:
					lim *= _p_range_curve[i]
				var off := cur - p_rest[i]
				if off.length_squared() > lim * lim:
					cur = p_rest[i] + off.limit_length(lim)
			if do_fric and cur.distance_squared_to(before) > 1e-8:
				p_prev[i] = p_prev[i].lerp(cur, fric * 0.6)
			p_pos[i] = cur

func _project_front_cloth_colliders(col_pad: float) -> void:
	if _front_cnt <= 0:
		return
	var leg_end := _arm_cap_cnt + _leg_cap_cnt
	var use_rc := _has_range_curve
	var skip_native_tie := _is_native_tie_active()
	for fs in _front_cnt:
		var zf := _front_zones[fs]
		if skip_native_tie and zf == Zone.NECKTIE:
			continue
		if _z_enabled[zf] <= 0.5:
			continue
		var fric := _z_friction[zf]
		var do_fric := _tick_has_fric and fric > 0.001
		var en_range := _z_en_range[zf] > 0.5
		var rs := _z_range_scale[zf]
		var is_tie := (zf == Zone.NECKTIE)
		for i in range(_front_starts[fs], _front_ends[fs]):
			if p_inv_mass[i] <= 0.0:
				continue
			var cur := p_pos[i]
			var before := cur if do_fric else Vector3.ZERO
			# 2 Torso OBB boxes (front-biased push so front cloth never flips behind torso).
			if _box_cnt > 0 and cur.x >= _r_torso_min.x and cur.x <= _r_torso_max.x and cur.y >= _r_torso_min.y and cur.y <= _r_torso_max.y and cur.z >= _r_torso_min.z and cur.z <= _r_torso_max.z:
				for bi in _box_cnt:
					var h := _rbox_half[bi]
					var ex := h.x + col_pad; var ey := h.y + col_pad; var ez := h.z + col_pad
					var lp: Vector3 = _rbox_inv[bi] * cur
					if absf(lp.x) < ex and absf(lp.y) < ey and absf(lp.z) < ez:
						var dx := ex - absf(lp.x); var dy := ey - absf(lp.y); var dz := ez - absf(lp.z)
						if dz <= dx and dz <= dy:
							lp.z = ez if lp.z >= -0.025 else -ez
						elif dx <= dy:
							lp.x = -ex if lp.x < 0.0 else ex
						else:
							lp.y = -ey if lp.y < 0.0 else ey
						cur = _rbox_xf[bi] * lp
			# 2 Chest/Bust spheres.
			if _chest_cnt > 0 and cur.x >= _r_chest_min.x and cur.x <= _r_chest_max.x and cur.y >= _r_chest_min.y and cur.y <= _r_chest_max.y and cur.z >= _r_chest_min.z and cur.z <= _r_chest_max.z:
				var chr := _chest_r + col_pad
				var chr2 := chr * chr
				for si in _chest_cnt:
					var cd := cur - _rchest_c[si]
					var cl2 := cd.length_squared()
					if cl2 < chr2 and cl2 > 1e-8:
						cur = _rchest_c[si] + cd * (chr / sqrt(cl2))
			# 4 Arm tapered capsules (left + right).
			if _larm_cap_end > 0 and cur.x >= _r_larm_min.x and cur.x <= _r_larm_max.x and cur.y >= _r_larm_min.y and cur.y <= _r_larm_max.y and cur.z >= _r_larm_min.z and cur.z <= _r_larm_max.z:
				for ci in _larm_cap_end:
					var ab := _rcap_ab[ci]
					var tc := clampf((cur - _rcap_a[ci]).dot(ab) * _rcap_inv_l2[ci], 0.0, 1.0)
					var cp := _rcap_a[ci] + ab * tc
					var rad := _rcap_ra[ci] + _rcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			if _arm_cap_cnt > _larm_cap_end and cur.x >= _r_rarm_min.x and cur.x <= _r_rarm_max.x and cur.y >= _r_rarm_min.y and cur.y <= _r_rarm_max.y and cur.z >= _r_rarm_min.z and cur.z <= _r_rarm_max.z:
				for ci in range(_larm_cap_end, _arm_cap_cnt):
					var ab := _rcap_ab[ci]
					var tc := clampf((cur - _rcap_a[ci]).dot(ab) * _rcap_inv_l2[ci], 0.0, 1.0)
					var cp := _rcap_a[ci] + ab * tc
					var rad := _rcap_ra[ci] + _rcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			# 4 Thigh/Calf tapered capsules.
			if _leg_cap_cnt > 0 and cur.x >= _r_leg_min.x and cur.x <= _r_leg_max.x and cur.y >= _r_leg_min.y and cur.y <= _r_leg_max.y and cur.z >= _r_leg_min.z and cur.z <= _r_leg_max.z:
				for ci in range(_arm_cap_cnt, leg_end):
					var ab := _rcap_ab[ci]
					var tc := clampf((cur - _rcap_a[ci]).dot(ab) * _rcap_inv_l2[ci], 0.0, 1.0)
					var cp := _rcap_a[ci] + ab * tc
					var rad := _rcap_ra[ci] + _rcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			# Front-body support plane + layered outward cap for skirt-like flaps.
			var ln := p_live_norm[i]
			var dn := (cur - p_rest[i]).dot(ln)
			var min_dn := -p_front_allow_back[i]
			if dn < min_dn:
				cur += ln * (min_dn - dn)
				dn = min_dn
			if not is_tie:
				var max_dn := p_front_max_fwd[i]
				if dn > max_dn:
					cur -= ln * (dn - max_dn)
					dn = max_dn
			if en_range:
				var lim := p_max_dist[i] * rs
				if use_rc:
					lim *= _p_range_curve[i]
				var off := cur - p_rest[i]
				if off.length_squared() > lim * lim:
					cur = p_rest[i] + off.limit_length(lim)
					dn = (cur - p_rest[i]).dot(ln)
					if dn < min_dn:
						cur += ln * (min_dn - dn)
						dn = min_dn
			var clr := dn - min_dn
			if is_tie:
				_tie_min_front_clr = minf(_tie_min_front_clr, clr)
			else:
				_flap_min_front_clr = minf(_flap_min_front_clr, clr)
			if do_fric and cur.distance_squared_to(before) > 1e-8:
				p_prev[i] = p_prev[i].lerp(cur, fric * 0.6)
			p_pos[i] = cur

func _project_range_and_plane(clearance: float) -> void:
	var all_range := _all_range_on
	for i in _act_hair_grp:
		var z_i: int = p_zone[i]
		var cur := p_pos[i]
		var n := p_norm[i]
		var rest_i := p_rest[i]
		var min_plane := p_support[i] + clearance
		var proj := cur.dot(n)
		if proj < min_plane:
			cur += n * (min_plane - proj)
		var offset := cur - rest_i
		if all_range or _z_en_range[z_i] > 0.5:
			if _z_use_min_nd[z_i] > 0.5 or _z_use_max_nd[z_i] > 0.5:
				var proj_n := offset.dot(n)
				var nk := _z_nd_stiff[z_i]
				if _z_use_min_nd[z_i] > 0.5 and proj_n < _z_min_nd[z_i]:
					offset += n * ((_z_min_nd[z_i] - proj_n) * nk)
				elif _z_use_max_nd[z_i] > 0.5 and proj_n > _z_max_nd[z_i]:
					offset -= n * ((proj_n - _z_max_nd[z_i]) * nk)
			elif z_i == Zone.TACHY_HAIR and p_row[i] < 2:
				var nd := offset.dot(n)
				if nd < 0.0:
					offset -= n * nd
			offset = offset.limit_length(_p_lim[i])
		cur = rest_i + offset
		proj = cur.dot(n)
		if proj < min_plane:
			cur += n * (min_plane - proj)
		p_pos[i] = cur

func _project_colliders_and_range(clearance: float, grouped_only := false, include_body := true) -> void:
	var has_prad := _tick_has_prad
	var has_fric := _tick_has_fric
	var all_range := _all_range_on
	var leg_end := _arm_cap_cnt + _leg_cap_cnt
	var ids: PackedInt32Array = _act_hair_grp if grouped_only else _act_hair_all
	var track_tail_aabb := include_body
	if track_tail_aabb:
		_tail_h_min = Vector3(INF, INF, INF)
		_tail_h_max = Vector3(-INF, -INF, -INF)
	for i in ids:
		var z_i: int = p_zone[i]
		var cur := p_pos[i]
		var rest_i := p_rest[i]
		var n := p_norm[i]
		var sup := p_support[i]
		var lim := _p_lim[i]
		var row_i := p_row[i]
		var range_on := all_range or _z_en_range[z_i] > 0.5
		var use_head_sph: bool = _has_head_sphere and ((z_i == Zone.PONYTAIL) or (z_i == Zone.FRONT_BANG) or (z_i == Zone.TACHY_HAIR and row_i >= 2))
		var is_long: bool = (z_i == Zone.PONYTAIL and row_i >= 1) or (z_i == Zone.TACHY_HAIR and row_i >= 2)
		var col_pad := _z_prad[z_i] if has_prad else 0.0
		var do_fric := has_fric and _z_friction[z_i] > 0.001
		var before_col := cur if do_fric else Vector3.ZERO
		if include_body and use_head_sph and cur.y >= _h_head_min_y:
			var r_safe := minf(_h_head_r + col_pad, _p_head_r_rest[i])
			if r_safe > 0.02:
				var dh := cur - _head_sph_center
				var dl2 := dh.length_squared()
				if dl2 < r_safe * r_safe and dl2 > 1e-8:
					cur = _head_sph_center + dh * (r_safe / sqrt(dl2))
		var in_larm := false
		var in_rarm := false
		if is_long and include_body:
			if _neck_cap_idx >= 0 and cur.x >= _h_neck_min.x and cur.x <= _h_neck_max.x and cur.y >= _h_neck_min.y and cur.y <= _h_neck_max.y and cur.z >= _h_neck_min.z and cur.z <= _h_neck_max.z:
				var nab := _hcap_ab[_neck_cap_idx]
				var nt := clampf((cur - _hcap_a[_neck_cap_idx]).dot(nab) * _hcap_inv_l2[_neck_cap_idx], 0.0, 1.0)
				var ncp := _hcap_a[_neck_cap_idx] + nab * nt
				var nrad := _hcap_ra[_neck_cap_idx] + _hcap_dr[_neck_cap_idx] * nt + col_pad
				var nd_v := cur - ncp
				var nl2 := nd_v.length_squared()
				if nl2 < nrad * nrad and nl2 > 1e-8:
					cur = ncp + nd_v * (nrad / sqrt(nl2))
			if _box_cnt > 0 and cur.x >= _h_torso_min.x and cur.x <= _h_torso_max.x and cur.y >= _h_torso_min.y and cur.y <= _h_torso_max.y and cur.z >= _h_torso_min.z and cur.z <= _h_torso_max.z:
				for bi in _box_cnt:
					var h := _hbox_half[bi]
					var ex := h.x + col_pad; var ey := h.y + col_pad; var ez := h.z + col_pad
					var lp: Vector3 = _hbox_inv[bi] * cur
					if absf(lp.x) < ex and absf(lp.y) < ey and absf(lp.z) < ez:
						var dx := ex - absf(lp.x); var dy := ey - absf(lp.y); var dz := ez - absf(lp.z)
						if dz <= dx and dz <= dy:
							lp.z = -ez if lp.z <= 0.005 else ez
						elif dx <= dy:
							lp.x = -ex if lp.x < 0.0 else ex
						else:
							lp.y = -ey if lp.y < 0.0 else ey
						cur = _hbox_xf[bi] * lp
			if _chest_cnt > 0 and cur.x >= _h_chest_min.x and cur.x <= _h_chest_max.x and cur.y >= _h_chest_min.y and cur.y <= _h_chest_max.y and cur.z >= _h_chest_min.z and cur.z <= _h_chest_max.z:
				var chr_h := _chest_r + col_pad
				var chr2_h := chr_h * chr_h
				for si in _chest_cnt:
					var cd_h := cur - _hchest_c[si]
					var cl2_h := cd_h.length_squared()
					if cl2_h < chr2_h and cl2_h > 1e-8:
						cur = _hchest_c[si] + cd_h * (chr_h / sqrt(cl2_h))
			if _leg_cap_cnt > 0 and cur.x >= _h_leg_min.x and cur.x <= _h_leg_max.x and cur.y >= _h_leg_min.y and cur.y <= _h_leg_max.y and cur.z >= _h_leg_min.z and cur.z <= _h_leg_max.z:
				for ci in range(_arm_cap_cnt, leg_end):
					var ab := _hcap_ab[ci]
					var tc := clampf((cur - _hcap_a[ci]).dot(ab) * _hcap_inv_l2[ci], 0.0, 1.0)
					var cp := _hcap_a[ci] + ab * tc
					var rad := _hcap_ra[ci] + _hcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			if _larm_cap_end > 0 and cur.x >= _h_larm_min.x and cur.x <= _h_larm_max.x and cur.y >= _h_larm_min.y and cur.y <= _h_larm_max.y and cur.z >= _h_larm_min.z and cur.z <= _h_larm_max.z:
				in_larm = true
				for ci in _larm_cap_end:
					var ab := _hcap_ab[ci]
					var tc := clampf((cur - _hcap_a[ci]).dot(ab) * _hcap_inv_l2[ci], 0.0, 1.0)
					var cp := _hcap_a[ci] + ab * tc
					var rad := _hcap_ra[ci] + _hcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))
			if _arm_cap_cnt > _larm_cap_end and cur.x >= _h_rarm_min.x and cur.x <= _h_rarm_max.x and cur.y >= _h_rarm_min.y and cur.y <= _h_rarm_max.y and cur.z >= _h_rarm_min.z and cur.z <= _h_rarm_max.z:
				in_rarm = true
				for ci in range(_larm_cap_end, _arm_cap_cnt):
					var ab := _hcap_ab[ci]
					var tc := clampf((cur - _hcap_a[ci]).dot(ab) * _hcap_inv_l2[ci], 0.0, 1.0)
					var cp := _hcap_a[ci] + ab * tc
					var rad := _hcap_ra[ci] + _hcap_dr[ci] * tc + col_pad
					var d := cur - cp
					var l2 := d.length_squared()
					if l2 < rad * rad and l2 > 1e-8:
						cur = cp + d * (rad / sqrt(l2))

		# Hard outward supporting-plane clearance & Local Range clamp.
		var min_plane := sup + clearance
		var proj := cur.dot(n)
		if proj < min_plane:
			cur += n * (min_plane - proj)
		var offset := cur - rest_i
		if range_on:
			if _z_use_min_nd[z_i] > 0.5 or _z_use_max_nd[z_i] > 0.5:
				var proj_n := offset.dot(n)
				var nk := _z_nd_stiff[z_i]
				if _z_use_min_nd[z_i] > 0.5 and proj_n < _z_min_nd[z_i]:
					offset += n * ((_z_min_nd[z_i] - proj_n) * nk)
				elif _z_use_max_nd[z_i] > 0.5 and proj_n > _z_max_nd[z_i]:
					offset -= n * ((proj_n - _z_max_nd[z_i]) * nk)
			elif _z_sim_method[z_i] == 2 and (_z_dist_k[z_i] > 0.001 or _z_dist_max[z_i] > 0.0):
				var dn := offset.dot(n)
				var dnk := _z_dist_nk[z_i]
				if dn < _z_dist_min_n[z_i]:
					offset += n * ((_z_dist_min_n[z_i] - dn) * dnk)
				elif _z_dist_max_n[z_i] > -0.095 and dn > _z_dist_max_n[z_i]:
					offset -= n * ((dn - _z_dist_max_n[z_i]) * dnk)
				if _z_dist_max[z_i] > 0.0:
					var ol := offset.length()
					if ol > _z_dist_max[z_i]:
						offset = offset.lerp(offset * (_z_dist_max[z_i] / ol), maxf(_z_dist_k[z_i], 0.25))
			elif z_i == Zone.TACHY_HAIR and row_i < 2:
				var nd := offset.dot(n)
				if nd < 0.0:
					offset -= n * nd
			offset = offset.limit_length(lim)
		cur = rest_i + offset
		proj = cur.dot(n)
		if proj < min_plane:
			cur += n * (min_plane - proj)

		# Constrained tangent-slide projection for ponytail vs overlapping arm's tapered capsules.
		if z_i == Zone.PONYTAIL and row_i >= 1 and (in_larm or in_rarm):
			var c_start := 0 if in_larm else _larm_cap_end
			var c_end := _arm_cap_cnt if in_rarm else _larm_cap_end
			for _ai in 6:
				var pushed := false
				for ci in range(c_start, c_end):
					if ci == _larm_cap_end and not in_rarm:
						break
					var t_c := clampf((cur - _hcap_a[ci]).dot(_hcap_ab[ci]) * _hcap_inv_l2[ci], 0.0, 1.0)
					var cp := _hcap_a[ci] + _hcap_ab[ci] * t_c
					var cr := _hcap_ra[ci] + _hcap_dr[ci] * t_c + col_pad
					var d_cap := cur - cp
					var dl2 := d_cap.length_squared()
					if dl2 < cr * cr:
						pushed = true
						var dl_cap := sqrt(dl2)
						var u := (d_cap / dl_cap) if dl_cap > 0.0001 else (cur - rest_i).normalized()
						if u.is_zero_approx():
							u = Vector3.UP
						var out_pt := cp + u * (cr + 0.0005)
						if range_on:
							var off_out := out_pt - rest_i
							if off_out.length_squared() > lim * lim:
								var to_rest := rest_i - out_pt
								var tang := to_rest - u * to_rest.dot(u)
								if tang.length_squared() < 0.000001:
									tang = u.cross(Vector3.UP if absf(u.y) < 0.9 else Vector3.RIGHT)
								if not tang.is_zero_approx():
									var slide := minf(tang.length(), (off_out.length() - lim) * 1.5 + 0.008)
									out_pt += tang.normalized() * slide
									var t2 := clampf((out_pt - _hcap_a[ci]).dot(_hcap_ab[ci]) * _hcap_inv_l2[ci], 0.0, 1.0)
									var cp2 := _hcap_a[ci] + _hcap_ab[ci] * t2
									var cr2 := _hcap_ra[ci] + _hcap_dr[ci] * t2 + col_pad
									var d2 := out_pt - cp2
									var l2 := d2.length_squared()
									if l2 > 1e-8:
										out_pt = cp2 + d2 * ((cr2 + 0.0005) / sqrt(l2))
						cur = out_pt
				if not pushed:
					break
				if range_on:
					var off2 := cur - rest_i
					if off2.length_squared() > lim * lim:
						cur = rest_i + off2.limit_length(lim)
				proj = cur.dot(n)
				if proj < min_plane:
					cur += n * (min_plane - proj)
		if do_fric and cur.distance_squared_to(before_col) > 1e-8:
			p_prev[i] = p_prev[i].lerp(cur, _z_friction[z_i] * 0.6)
		p_pos[i] = cur
		if track_tail_aabb and z_i == Zone.PONYTAIL and row_i >= 1:
			_tail_h_min = _tail_h_min.min(cur)
			_tail_h_max = _tail_h_max.max(cur)

func _project_ground_plane() -> void:
	if not ground_plane_enabled:
		return
	for fi in _act_free_cnt:
		var i := _act_free_ids[fi]
		var z_i := p_zone[i]
		var is_rig := _is_rig_space_zone(z_i)
		var gn := _rg_n if is_rig else _hg_n
		var gd := _rg_d if is_rig else _hg_d
		var inv_s := _rg_inv_s if is_rig else _hg_inv_s
		var pad_l := maxf(0.004, _z_prad[z_i]) * inv_s
		var cur := p_pos[i]
		var proj := cur.dot(gn)
		var min_g := gd + pad_l
		if proj < min_g:
			cur += gn * (min_g - proj)
			var vel_g := cur - p_prev[i]
			var vn := vel_g.dot(gn)
			if vn < 0.0:
				vel_g -= gn * vn
			var g_fric := clampf(maxf(_z_friction[z_i], 0.35), 0.0, 0.95)
			var vt := vel_g - gn * vel_g.dot(gn)
			vel_g -= vt * (g_fric * 0.55)
			p_prev[i] = cur - vel_g
			p_pos[i] = cur

func apply_preset(preset_name: String) -> void:
	if not PRESETS.has(preset_name):
		return
	var p: Dictionary = PRESETS[preset_name]
	for k in p:
		params[k] = p[k]
	_active_preset = preset_name
	_sync_all_parts_from_global(false)

func reset_state() -> void:
	fresh = true
	_has_actor_prev = false
	_min_gap_seen = INF
	_peak_seen = 0.0
	_peak_seen_sq = 0.0
	_wing_peak_seen = 0.0
	_wing_peak_seen_sq = 0.0
	_min_ground_clr_seen = INF
	_tie_peak_seen = 0.0
	_tie_peak_seen_sq = 0.0
	_flap_peak_seen = 0.0
	_flap_peak_seen_sq = 0.0
	_tie_min_front_clr = 99.0
	_flap_min_front_clr = 99.0
	_tie_native_reset = true
	_tie_last_layered_stats = {}
	_tie_native_solve_us = 0.0
	_tie_targets.clear()
	_tie_ref_live.clear()
	_tie_shapes.clear()
	for i in p_pos.size():
		p_pos[i] = p_rest[i]
		p_prev[i] = p_rest[i]

func _closest_on_seg(pt: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab := b - a
	var denom := ab.length_squared()
	if denom < 1e-8:
		return a
	return a + ab * clampf((pt - a).dot(ab) / denom, 0.0, 1.0)

func _clamp_rail_arc(ids: Array, bang_max_rad: float, bang_alpha_s: float, head_up_l: Vector3) -> void:
	var acc_q := Quaternion.IDENTITY
	var cnt := ids.size()
	for r in range(cnt - 1):
		var pa := int(ids[r])
		var pb := int(ids[r + 1])
		var rest_d := p_rest[pb] - p_rest[pa]
		var seg_l := rest_d.length()
		if seg_l < 1e-5:
			continue
		var rd := rest_d / seg_l
		var seg_s := clampf(0.5 * (p_vtx_stiff[pa] + p_vtx_stiff[pb]) * bang_alpha_s, 0.0, 1.0)
		var d_cur := p_pos[pb] - p_pos[pa]
		var ref_d := rd if r == 0 else (acc_q * rd)
		# Asymmetric skyward-permissive cone: keep forehead/lateral anti-kink strict while opening upward+outward arc.
		var d_norm := d_cur.normalized()
		var sky_dir := (head_up_l * 0.78 + p_norm[pb] * 0.62).normalized()
		var up_gain := clampf((d_norm.dot(sky_dir) - ref_d.dot(sky_dir)) / 0.65, 0.0, 1.0)
		var mult_base := lerpf(0.55, 0.30, seg_s) if r == 0 else lerpf(1.05, 0.55, seg_s)
		var mult_sky := lerpf(0.95, 0.65, seg_s) if r == 0 else lerpf(1.25, 0.80, seg_s)
		var max_step := bang_max_rad * lerpf(mult_base, mult_sky, up_gain)
		d_cur = _clamp_dir_cone(d_cur, ref_d, max_step)
		p_pos[pb] = p_pos[pa] + d_cur * seg_l
		acc_q = Quaternion(rd, d_cur)

func _rebuild_sim_caches(iters: int) -> void:
	var n := p_pos.size()
	var use_range_curve := _has_range_curve
	var use_sl_c := _has_sl_curve
	var use_bl_c := _has_bl_curve
	var use_tl_c := _has_tl_curve
	_act_free_ids.clear()
	_disabled_p_ids.clear()
	_act_hair_all.clear()
	_act_hair_grp.clear()
	_p_lim.resize(n); _p_force.resize(n); _p_restore_k.resize(n); _p_hang_k.resize(n)
	_p_drag_k.resize(n); _p_wind_k.resize(n); _p_tail_sway_k.resize(n)
	_p_bang_lift_k.resize(n); _p_phase_off.resize(n)
	var skip_native_tie := _is_native_tie_active()
	for i in n:
		if p_inv_mass[i] <= 0.0:
			continue
		var z_i: int = p_zone[i]
		if _z_enabled[z_i] <= 0.5:
			_disabled_p_ids.append(i)
			continue
		# 네이티브 EzClothSolver가 넥타이를 구동할 때는 GDScript 중복 계산에서 제외한다.
		if skip_native_tie and z_i == Zone.NECKTIE:
			continue
		_act_free_ids.append(i)
		if i < _hair_p_end:
			_act_hair_all.append(i)
			if z_i != Zone.SIDE_HAIR:
				_act_hair_grp.append(i)
		var is_eve_bangs: bool = (z_i == Zone.FRONT_BANG)
		var is_side: bool = (z_i == Zone.SIDE_HAIR)
		var is_ponytail: bool = (z_i == Zone.PONYTAIL)
		var is_wing: bool = (z_i == Zone.ARM_WING)
		var is_tie: bool = (z_i == Zone.NECKTIE)
		var is_flap: bool = (z_i == Zone.FRONT_FLAP)
		var is_rig: bool = is_wing or is_tie or is_flap
		var row_i: int = p_row[i]
		var vs: float = clampf(p_vtx_stiff[i] * _z_bang_alpha, 0.0, 1.0) if is_eve_bangs else 0.0
		var tail_slot := p_tail_slot[i]
		var lim := p_max_dist[i] * _z_range_scale[z_i]
		if _z_lr_max_cm[z_i] >= 0.0:
			lim = minf(lim, _z_lr_max_cm[z_i] * 0.01)
		if use_range_curve:
			lim *= _p_range_curve[i]
		if is_eve_bangs:
			lim = minf(lim, 0.26)
		elif is_side:
			lim = minf(lim, p_max_dist[i] * _z_side_scale) if p_max_dist[i] > 0.0145 else minf(lim, 0.014 * _z_side_scale)
		elif is_ponytail:
			lim = minf(lim, 0.46)
		elif is_tie:
			lim = minf(lim, 0.24)
		elif is_flap:
			lim = minf(lim, 0.065)
		_p_lim[i] = lim
		var restore_k := 0.0
		if _z_en_range[z_i] > 0.5:
			var rs_z := _z_range_stiff[z_i]
			restore_k = rs_z * 90.0
			if is_side:
				restore_k = maxf(rs_z, 0.40) * 150.0
			elif is_eve_bangs:
				restore_k = maxf(rs_z * 45.0, lerpf(2.2, 72.0, vs * vs))
			elif is_tie:
				restore_k = maxf(rs_z * 60.0, 8.0)
			elif is_flap:
				restore_k = maxf(rs_z * 85.0, 28.0)
			elif source_label == "tachy" and row_i == 1:
				restore_k = maxf(rs_z, 0.16) * 95.0
			restore_k = maxf(restore_k, p_alpha_restore[i])
			if use_range_curve:
				restore_k *= _p_range_curve[i]
		_p_restore_k[i] = restore_k
		_p_hang_k[i] = 0.0 if is_rig else ((0.24 if is_ponytail else (0.02 if is_side else (0.03 if is_eve_bangs else 0.08))) * _z_grav[z_i])
		var drag_k := (0.25 * _z_side_scale) if is_side else (lerpf(4.2, 0.8, vs) if is_eve_bangs else (1.8 if is_wing else (1.4 if is_tie else (0.85 if is_flap else 1.2))))
		_p_drag_k[i] = drag_k * p_alpha_wind[i] * (1.0 - _z_wdamp_loc[z_i])
		if is_wing:
			_p_wind_k[i] = _z_wind[z_i] * 8.4 * p_alpha_wind[i]
			_p_tail_sway_k[i] = 0.0
		elif is_tie:
			_p_wind_k[i] = _z_wind[z_i] * 7.0 * p_alpha_wind[i]
			_p_tail_sway_k[i] = 0.0
		elif is_flap:
			_p_wind_k[i] = _z_wind[z_i] * 3.8 * p_alpha_wind[i]
			_p_tail_sway_k[i] = 0.0
		else:
			var t_gain := float(TAIL_GAINS[clampi(tail_slot, 0, TAIL_GAINS.size() - 1)]) if is_ponytail else 1.0
			var lg := p_layer_gain[i] if (is_eve_bangs and i < p_layer_gain.size()) else 1.0
			var w_mult := (0.14 * _z_side_scale) if is_side else (lerpf(1.35, 0.15, vs) * lg if is_eve_bangs else ((0.55 if row_i <= 1 else (0.85 if row_i == 2 else 1.0)) * t_gain))
			_p_wind_k[i] = _z_wind[z_i] * 9.2 * w_mult * p_alpha_wind[i]
			_p_tail_sway_k[i] = (_z_wind[z_i] * 1.45 * p_alpha_wind[i] * clampf(float(row_i - 1) / 5.0, 0.0, 1.0)) if (is_ponytail and row_i >= 2) else 0.0
		var bl_gain := p_layer_gain[i] if (is_eve_bangs and i < p_layer_gain.size()) else 1.0
		_p_bang_lift_k[i] = (7.8 * (1.0 - vs) * _z_bang_lift * bl_gain) if (is_eve_bangs and _z_bang_lift > 0.001) else 0.0
		if is_eve_bangs:
			var b_col := int(_bang_cols.get(p_strand_id[i], p_strand_id[i]))
			var b_is_out := str(_bang_layers.get(p_strand_id[i], "out")) == "out"
			_p_phase_off[i] = -float(row_i) * 0.65 + float(b_col) * 1.45 + (1.9 if b_is_out else 0.0)
		else:
			_p_phase_off[i] = -float(row_i) * 0.65 + float(p_strand_id[i]) * (1.73 if is_ponytail else 1.17)
	_act_free_cnt = _act_free_ids.size()

	_asl_a.clear(); _asl_b.clear(); _asl_len.clear(); _asl_ka.clear(); _asl_kb.clear(); _asl_stretch_lim.clear(); _asl_comp_lim.clear()
	_all_std_limits_default = true
	for z in ZONE_COUNT:
		if _z_enabled[z] > 0.5 and _z_en_std[z] > 0.5:
			var pcz: Dictionary = (part_params.get(z, {}) as Dictionary).get("prop_curves", {})
			if _z_stretch_lim[z] < 0.999 or _z_comp_lim[z] < 0.999 or (pcz is Dictionary and (pcz.has("stretch_limit") or pcz.has("compression_limit"))):
				_all_std_limits_default = false
				break
	if _any_std_on:
		for li in _sl_cnt:
			var a := _sl_a[li]
			var b := _sl_b[li]
			var ima := p_inv_mass[a]
			var imb := p_inv_mass[b]
			var sum_im := ima + imb
			if sum_im <= 0.0:
				continue
			var za := p_zone[a]
			if _z_enabled[za] <= 0.5 or _z_en_std[za] <= 0.5:
				continue
			if skip_native_tie and (za == Zone.NECKTIE or p_zone[b] == Zone.NECKTIE):
				continue
			var lkind := _sl_kind[li]
			var pcz_l: Dictionary = (part_params.get(za, {}) as Dictionary).get("prop_curves", {})
			var t_mid := 0.5 * (p_t[a] + p_t[b])
			var k := _z_stiff[za]
			if lkind == 1:
				k = maxf(k, 0.88)
			elif lkind == 2:
				var lat_k := _z_lat[za]
				var sh_k := _z_shear[za]
				if pcz_l is Dictionary and pcz_l.has("lateral_stiffness"):
					lat_k *= eval_spring_curve(t_mid, pcz_l["lateral_stiffness"])
				if pcz_l is Dictionary and pcz_l.has("shear_stiffness"):
					sh_k *= eval_spring_curve(t_mid, pcz_l["shear_stiffness"])
				k = maxf(lat_k * sh_k, (0.35 if za == Zone.FRONT_BANG else 0.45) * sh_k)
			elif lkind == 3:
				var zb := p_zone[b]
				if za == Zone.SIDE_HAIR or zb == Zone.SIDE_HAIR:
					continue
				var lat_k3 := _z_lat[za]
				if pcz_l is Dictionary and pcz_l.has("lateral_stiffness"):
					lat_k3 *= eval_spring_curve(t_mid, pcz_l["lateral_stiffness"])
				if za == Zone.FRONT_BANG and zb == Zone.FRONT_BANG:
					var vs_ab := clampf(0.5 * (p_vtx_stiff[a] + p_vtx_stiff[b]) * _z_bang_alpha, 0.0, 1.0)
					k = maxf(lat_k3, lerpf(_z_bang_bend * 0.18, _z_bang_bend * 0.72, vs_ab))
				elif za == Zone.PONYTAIL and zb == Zone.PONYTAIL:
					k = lat_k3 * 0.65
				else:
					k = lat_k3
			if use_sl_c:
				k *= _sl_curve[li]
			if k <= 0.001:
				continue
			_asl_a.append(a); _asl_b.append(b); _asl_len.append(_sl_len[li])
			_asl_ka.append((k * ima) / sum_im); _asl_kb.append((k * imb) / sum_im)
			if not _all_std_limits_default:
				var slim := _z_stretch_lim[za]
				var clim := _z_comp_lim[za]
				if pcz_l is Dictionary:
					if pcz_l.has("stretch_limit"):
						slim *= eval_spring_curve(t_mid, pcz_l["stretch_limit"])
					if pcz_l.has("compression_limit"):
						clim *= eval_spring_curve(t_mid, pcz_l["compression_limit"])
				_asl_stretch_lim.append(slim)
				_asl_comp_lim.append(clim)
	_asl_cnt = _asl_a.size()

	_astitch_a.clear(); _astitch_b.clear(); _astitch_len.clear(); _astitch_k.clear()
	var any_stitch := false
	for z in ZONE_COUNT:
		if _z_enabled[z] > 0.5 and _z_en_stitch[z] > 0.5 and _z_stitch[z] > 0.001:
			any_stitch = true
			break
	if any_stitch:
		for li in _sl_cnt:
			if _sl_kind[li] != 1 and _sl_kind[li] != 3:
				continue
			var a := _sl_a[li]
			var b := _sl_b[li]
			if p_inv_mass[a] + p_inv_mass[b] <= 0.0:
				continue
			var za := p_zone[a]
			if _z_enabled[za] <= 0.5 or _z_en_stitch[za] <= 0.5 or _z_stitch[za] <= 0.001:
				continue
			if skip_native_tie and (za == Zone.NECKTIE or p_zone[b] == Zone.NECKTIE):
				continue
			var stk := _z_stitch[za]
			var pp_st: Dictionary = part_params.get(za, {})
			var pcz_st: Dictionary = pp_st.get("prop_curves", {}) if pp_st.get("prop_curves", {}) is Dictionary else {}
			var cv_st: Dictionary = pcz_st["stitch_stiffness"] if pcz_st.has("stitch_stiffness") else pp_st.get("stitch_curve", DEFAULT_SPRING_CURVE)
			stk *= eval_spring_curve(0.5 * (p_t[a] + p_t[b]), cv_st)
			if stk > 0.001:
				_astitch_a.append(a); _astitch_b.append(b); _astitch_len.append(_sl_len[li] + _z_stitch_dist[za]); _astitch_k.append(stk)
	_astitch_cnt = _astitch_a.size()
	_abl_a.clear(); _abl_b.clear(); _abl_len.clear(); _abl_ka.clear(); _abl_kb.clear()
	if _any_bend_on:
		for bi in _bl_cnt:
			var a := _bl_a[bi]
			var b := _bl_b[bi]
			var ima := p_inv_mass[a]
			var imb := p_inv_mass[b]
			var sum_im := ima + imb
			if sum_im <= 0.0:
				continue
			var za := p_zone[a]
			if _z_enabled[za] <= 0.5 or _z_en_bend[za] <= 0.5:
				continue
			if skip_native_tie and (za == Zone.NECKTIE or p_zone[b] == Zone.NECKTIE):
				continue
			var bk := _z_bend[za]
			if za == Zone.FRONT_BANG or p_zone[b] == Zone.FRONT_BANG:
				var vs_b := clampf(0.5 * (p_vtx_stiff[a] + p_vtx_stiff[b]) * _z_bang_alpha, 0.0, 1.0)
				bk = maxf(bk, lerpf(_z_bang_bend * 0.25, _z_bang_bend * 0.90, vs_b))
			elif za == Zone.PONYTAIL or p_zone[b] == Zone.PONYTAIL:
				bk = maxf(bk, 0.22)
			var b_ang_boost := 1.0 + (180.0 - _z_bend_max_ang[za]) / 180.0 * 0.45
			bk = clampf(bk * b_ang_boost, 0.0, 1.0)
			if use_bl_c:
				bk *= _bl_curve[bi]
			if bk <= 0.001:
				continue
			var w_b := 1.0 - pow(1.0 - clampf(bk * 0.5, 0.0, 0.99), float(iters))
			var rest_b := _bl_len[bi] * lerpf(1.0, maxf(0.5, minf(1.2, _z_bend_curv[za])), 0.22) * (1.0 + _z_bend_flat[za] * 0.08)
			_abl_a.append(a); _abl_b.append(b); _abl_len.append(rest_b)
			_abl_ka.append((w_b * ima) / sum_im); _abl_kb.append((w_b * imb) / sum_im)
	_abl_cnt = _abl_a.size()

	_atl_anc.clear(); _atl_idx.clear(); _atl_max_l.clear(); _atl_max_l2.clear(); _atl_zs.clear()
	if _any_stretch_on:
		for ti in _tl_cnt:
			var idx := _tl_idx[ti]
			if p_inv_mass[idx] <= 0.0:
				continue
			var zt := p_zone[idx]
			if _z_enabled[zt] <= 0.5 or _z_en_stretch[zt] <= 0.5:
				continue
			if skip_native_tie and zt == Zone.NECKTIE:
				continue
			var zs := lerpf(_z_stretch[zt], 1.0, _z_str_rigid[zt])
			if use_tl_c:
				zs *= _tl_curve[ti]
			if zs <= 0.001:
				continue
			var max_l := _tl_max_len[ti] * _z_stretch_mult[zt]
			_atl_anc.append(_tl_anchor[ti]); _atl_idx.append(idx)
			_atl_max_l.append(max_l); _atl_max_l2.append(max_l * max_l); _atl_zs.append(zs)
	_atl_cnt = _atl_idx.size()

func tick(head_world: Transform3D, dt: float, root_velocity := Vector3.ZERO) -> void:
	if not rig or head_bone < 0 or p_pos.is_empty():
		return
	if dt <= 0.0:
		return
	var _t0 := Time.get_ticks_usec()
	_clock += dt
	var actor_xf := rig.global_transform
	var gy_w := ground_plane_y if _has_explicit_ground_plane else actor_xf.origin.y
	var hv := Vector3(head_world.basis.x.y, head_world.basis.y.y, head_world.basis.z.y)
	var hl := maxf(1e-5, hv.length())
	_hg_n = hv / hl
	_hg_inv_s = 1.0 / hl
	_hg_d = (gy_w - head_world.origin.y) * _hg_inv_s
	var rv := Vector3(actor_xf.basis.x.y, actor_xf.basis.y.y, actor_xf.basis.z.y)
	var rl := maxf(1e-5, rv.length())
	_rg_n = rv / rl
	_rg_inv_s = 1.0 / rl
	_rg_d = (gy_w - actor_xf.origin.y) * _rg_inv_s
	var grav_local := head_world.basis.inverse() * (Vector3.DOWN * 9.81)
	var grav_rig := actor_xf.basis.inverse() * (Vector3.DOWN * 9.81)
	var head_up_l := (head_world.basis.inverse() * Vector3.UP).normalized()
	var has_wings := _wing_cnt > 0
	var has_front := _front_cnt > 0
	var has_rig_cloth := has_wings or has_front

	# Refresh live wing & front-cloth rest positions from animated anchor bones (zero drift when disabled or pinned).
	if has_wings:
		for wi_s in _wing_cnt:
			var ab_pose := rig.get_bone_global_pose(_wing_anchors[wi_s])
			for wi in range(_wing_starts[wi_s], _wing_ends[wi_s]):
				p_rest[wi] = ab_pose * p_anchor_local[wi]
	if has_front:
		for fs in _front_cnt:
			for fi in range(_front_starts[fs], _front_ends[fs]):
				var ab_pose_f := rig.get_bone_global_pose(p_anchor_bone[fi])
				p_rest[fi] = ab_pose_f * p_anchor_local[fi]
				var ln := (ab_pose_f.basis * p_anchor_norm_local[fi]).normalized()
				p_live_norm[fi] = p_norm[fi] if ln.is_zero_approx() else ln

	if not bool(params.enabled):
		for i in p_pos.size():
			p_pos[i] = p_rest[i]
			p_prev[i] = p_rest[i]
		last_wind_vec = Vector3.ZERO
		_apply_to_skeleton()
		_draw_debug(head_world)
		last_solve_us = Time.get_ticks_usec() - _t0
		return

	var tele_ok := bool(params.get("reset_after_teleport", true))
	var tele_dist := maxf(0.45, float(params.get("teleport_velocity", 1500.0)) * 0.01 * dt)
	var reset_now := fresh or (tele_ok and (head_world.origin.distance_to(previous.origin) > tele_dist or (has_rig_cloth and (not _has_actor_prev or actor_xf.origin.distance_to(_prev_actor_xf.origin) > tele_dist)))) or (has_rig_cloth and not _has_actor_prev)
	if reset_now:
		previous = head_world
		_prev_actor_xf = actor_xf
		_has_actor_prev = true
		last_speed = root_velocity
		_last_actor_speed = root_velocity
		_last_grav_local = grav_local
		fresh = false
		for i in p_pos.size():
			p_pos[i] = p_rest[i]
			p_prev[i] = p_rest[i]

	var count := p_pos.size()
	var substeps := clampi(int(params.substeps), 1, 4)
	var iters := clampi(int(params.iterations), 1, 6)
	var sub_dt := dt / float(substeps)
	var sub_dt2 := sub_dt * sub_dt
	var clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)

	# Unpack per-zone parameters once per tick into flat PackedFloat32Arrays.
	_all_std_on = true
	_all_bend_on = true
	_all_stretch_on = true
	_all_range_on = true
	_any_std_on = false
	_any_bend_on = false
	_any_stretch_on = false
	_tick_has_prad = false
	_tick_max_prad = 0.0
	_tick_has_fric = false
	for z in ZONE_COUNT:
		var pp: Dictionary = part_params.get(z, params)
		_z_enabled[z] = 1.0 if bool(pp.get("enabled", true)) else 0.0
		var en_std := bool(pp.get("enable_standard", true))
		var en_stretch := bool(pp.get("enable_stretch", true))
		var en_bend := bool(pp.get("enable_bend", true))
		var en_stitch := bool(pp.get("enable_stitch", false))
		var en_range := bool(pp.get("enable_local_range", true))
		_z_en_std[z] = 1.0 if en_std else 0.0
		_z_en_stretch[z] = 1.0 if en_stretch else 0.0
		_z_en_bend[z] = 1.0 if en_bend else 0.0
		_z_en_stitch[z] = 1.0 if en_stitch else 0.0
		_z_en_range[z] = 1.0 if en_range else 0.0
		if en_std: _any_std_on = true
		else: _all_std_on = false
		if en_stretch: _any_stretch_on = true
		else: _all_stretch_on = false
		if en_bend: _any_bend_on = true
		else: _all_bend_on = false
		if not en_range: _all_range_on = false
		_z_stiff[z] = clampf(float(pp.get("stiffness", params.stiffness)), 0.05, 1.0)
		_z_lat[z] = clampf(float(pp.get("lateral_stiffness", params.lateral_stiffness)), 0.0, 1.0)
		_z_shear[z] = clampf(float(pp.get("shear_stiffness", params.get("shear_stiffness", 1.0))), 0.0, 1.0)
		_z_stretch_lim[z] = clampf(float(pp.get("stretch_limit", params.get("stretch_limit", 1.0))), 0.5, 2.0)
		_z_comp_lim[z] = clampf(float(pp.get("compression_limit", params.get("compression_limit", 1.0))), 0.5, 1.0)
		_z_std_sub[z] = 1 if bool(pp.get("standard_use_substep", false)) else 0
		_z_stitch[z] = clampf(float(pp.get("stitch_stiffness", params.get("stitch_stiffness", 0.0))), 0.0, 1.0)
		_z_stitch_dist[z] = clampf(float(pp.get("allowed_stitch_distance", params.get("allowed_stitch_distance", 0.05))), 0.0, 0.5)
		_z_stitch_sub[z] = 1 if bool(pp.get("stitch_use_substep", false)) else 0
		_z_bend[z] = clampf(float(pp.get("bend_stiffness", params.bend_stiffness)), 0.0, 1.0)
		_z_bend_curv[z] = clampf(float(pp.get("bend_curvature", params.get("bend_curvature", 1.0))), 0.0, 2.0)
		_z_bend_flat[z] = clampf(float(pp.get("bend_flatness", params.get("bend_flatness", 0.0))), 0.0, 1.0)
		_z_bend_max_ang[z] = clampf(float(pp.get("bend_max_angle_deg", params.get("bend_max_angle_deg", 180.0))), 1.0, 180.0)
		_z_bend_sub[z] = 1 if bool(pp.get("bend_use_substep", false)) else 0
		_z_stretch[z] = clampf(float(pp.get("stretch_stiffness", params.stretch_stiffness)), 0.0, 1.0)
		_z_str_rigid[z] = clampf(float(pp.get("stretch_rigid_factor", params.get("stretch_rigid_factor", 0.0))), 0.0, 1.0)
		_z_str_sub[z] = 1 if bool(pp.get("stretch_use_substep", false)) else 0
		_z_allowed_stretch[z] = clampf(float(pp.get("allowed_stretch", params.get("allowed_stretch", 0.04))), 0.0, 0.50)
		_z_stretch_mult[z] = (1.0 + _z_allowed_stretch[z]) / 1.04
		_z_lr_max_cm[z] = clampf(float(pp.get("local_range_max_cm", params.get("local_range_max_cm", -1.0))), -1.0, 100.0)
		_z_use_blend_loc[z] = 1 if bool(pp.get("use_blend_translation", false)) else 0
		_z_min_blend_loc[z] = clampf(float(pp.get("min_translation_blend", 0.0)), 0.0, 1.0)
		_z_max_blend_loc[z] = clampf(float(pp.get("max_translation_blend", 1.0)), 0.0, 1.0)
		var damp_z := clampf(float(pp.get("damping", params.damping)), 0.004, 0.70)
		var fps_z := clampf(float(pp.get("target_framerate", params.get("target_framerate", 60.0))), 15.0, 240.0)
		var slow_z := clampf(float(pp.get("slow_motion_factor", params.get("slow_motion_factor", 1.0))), 0.05, 2.0)
		var prev_slow := slow_z if reset_now else maxf(0.05, _z_prev_slow_mo[z])
		_z_slow_mo[z] = slow_z
		_z_slow_ratio[z] = slow_z / prev_slow
		_z_prev_slow_mo[z] = slow_z
		var eff_dt_z := dt * slow_z
		var sub_dt_z := eff_dt_z / float(substeps)
		_z_sub_dt2[z] = sub_dt_z * sub_dt_z
		_z_step_keep[z] = pow(1.0 - damp_z, clampf(eff_dt_z * fps_z, 0.005, 4.0) / float(substeps))
		_z_inv_mass_scale[z] = 15.0 / maxf(0.1, float(pp.get("particle_mass", params.get("particle_mass", 15.0))))
		_z_sim_method[z] = clampi(int(pp.get("simulation_method", params.get("simulation_method", 0))), 0, 2)
		_z_dist_k[z] = clampf(float(pp.get("local_range_stiffness", params.get("local_range_stiffness", 0.0))), 0.0, 1.0)
		_z_dist_max[z] = float(pp.get("local_range_max_cm", params.get("local_range_max_cm", -1.0))) * 0.01
		_z_dist_nk[z] = clampf(float(pp.get("normal_stiffness", params.get("normal_stiffness", 1.0))), 0.0, 1.0)
		_z_dist_min_n[z] = float(pp.get("min_normal_dist", params.get("min_normal_dist", -0.04)))
		_z_dist_max_n[z] = float(pp.get("max_normal_dist", params.get("max_normal_dist", 0.24)))
		_z_range_scale[z] = maxf(0.05, float(pp.get("local_range_scale", params.local_range_scale)))
		_z_range_stiff[z] = clampf(float(pp.get("local_range_stiffness", params.local_range_stiffness)), 0.0, 1.0)
		var fric_z := clampf(float(pp.get("particle_friction", params.get("particle_friction", 0.0))), 0.0, 1.0)
		_z_friction[z] = fric_z
		if fric_z > 0.001: _tick_has_fric = true
		var prad_z := clampf(float(pp.get("particle_radius", params.get("particle_radius", 0.0))), 0.0, 5.0) * 0.01
		_z_prad[z] = prad_z
		if prad_z > 0.0001:
			_tick_has_prad = true
			_tick_max_prad = maxf(_tick_max_prad, prad_z)
		_z_wdamp_loc[z] = clampf(float(pp.get("world_damp_loc", params.get("world_damp_loc", 0.0))), 0.0, 1.0)
		_z_wdamp_rot[z] = clampf(float(pp.get("world_damp_rot", params.get("world_damp_rot", 0.0))), 0.0, 1.0)
		_z_grav[z] = float(pp.get("gravity_scale", params.gravity_scale))
		_z_wind[z] = clampf(float(pp.get("wind_scale", 1.0)), 0.0, 3.0)
		var nr_def: Dictionary = DEFAULT_NORMAL_RANGES[z]
		_z_use_min_nd[z] = 1.0 if bool(pp.get("use_min_normal_dist", nr_def.use_min_normal_dist)) else 0.0
		_z_min_nd[z] = clampf(float(pp.get("min_normal_dist", nr_def.min_normal_dist)), -0.30, 0.10)
		_z_use_max_nd[z] = 1.0 if bool(pp.get("use_max_normal_dist", nr_def.use_max_normal_dist)) else 0.0
		_z_max_nd[z] = clampf(float(pp.get("max_normal_dist", nr_def.max_normal_dist)), 0.0, 0.45)
		_z_nd_stiff[z] = clampf(float(pp.get("normal_stiffness", nr_def.normal_stiffness)), 0.0, 1.0)
	_tick_col_scale = clampf(float(params.get("radius_scale", 1.0)), 0.8, 1.2)
	var fb_pp: Dictionary = part_params.get(Zone.FRONT_BANG, params)
	var sd_pp: Dictionary = part_params.get(Zone.SIDE_HAIR, params)
	var tl_pp: Dictionary = part_params.get(Zone.PONYTAIL, params)
	_z_bang_alpha = clampf(float(fb_pp.get("bang_alpha_stiff", params.get("bang_alpha_stiff", 0.78))), 0.0, 1.0)
	_z_bang_bend = clampf(float(fb_pp.get("bang_bend_stiffness", params.get("bang_bend_stiffness", 0.58))), 0.10, 1.0)
	_z_bang_rad = deg_to_rad(clampf(float(fb_pp.get("bang_max_bend_deg", params.get("bang_max_bend_deg", 32.0))), 1.0, 75.0))
	_z_bang_lift = clampf(float(fb_pp.get("bang_lift", params.get("bang_lift", 1.15))), 0.0, 2.0)
	_z_side_scale = clampf(float(sd_pp.get("side_wisp_scale", params.get("side_wisp_scale", 0.45))), 0.0, 1.0)
	_z_clump = clampf(float(tl_pp.get("tail_anti_clump", 1.0)), 0.0, 2.0)
	_z_splay = clampf(float(tl_pp.get("tail_anti_splay", 1.0)), 0.0, 2.0)

	var cache_sig := _z_bang_alpha * 1.1 + _z_bang_bend * 1.3 + _z_bang_lift * 1.7 + _z_side_scale * 1.9 + _tick_col_scale * 2.3 + float(iters) * 97.0
	for z in ZONE_COUNT:
		cache_sig += (_z_enabled[z] * 3.0 + _z_en_std[z] * 5.0 + _z_en_stretch[z] * 7.0 + _z_en_bend[z] * 11.0 + _z_en_stitch[z] * 12.0 + _z_en_range[z] * 13.0 + _z_stiff[z] * 17.0 + _z_lat[z] * 19.0 + _z_shear[z] * 21.0 + _z_bend[z] * 23.0 + _z_bend_curv[z] * 24.0 + _z_bend_flat[z] * 25.0 + _z_bend_max_ang[z] * 26.0 + _z_stretch[z] * 29.0 + _z_str_rigid[z] * 30.0 + _z_allowed_stretch[z] * 31.0 + _z_range_scale[z] * 37.0 + _z_lr_max_cm[z] * 39.0 + _z_range_stiff[z] * 41.0 + _z_wdamp_loc[z] * 43.0 + _z_grav[z] * 47.0 + _z_wind[z] * 53.0 + _z_stretch_lim[z] * 59.0 + _z_comp_lim[z] * 61.0 + _z_stitch[z] * 67.0 + _z_stitch_dist[z] * 68.0 + _z_inv_mass_scale[z] * 71.0 + float(_z_sim_method[z]) * 73.0 + _z_dist_k[z] * 79.0) * float(z + 1)
	if _sim_cache_dirty or not is_equal_approx(cache_sig, _last_cache_sig):
		_rebuild_sim_caches(iters)
		_sim_cache_dirty = false
		_last_cache_sig = cache_sig
	if use_native_necktie and _tie_native_dirty and not _tie_p_ids.is_empty():
		_rebuild_native_necktie()
		_rebuild_sim_caches(iters)
		_sim_cache_dirty = false
		_last_cache_sig = cache_sig
	var skip_native_tie := _is_native_tie_active()

	var inv_rot: Basis = head_world.basis.inverse() * previous.basis
	var q_rot: Quaternion = inv_rot.get_rotation_quaternion().normalized()
	var q_ang := q_rot.get_angle()
	if q_ang > 0.0001:
		var q_use := Quaternion.IDENTITY.slerp(q_rot, minf(1.0, 0.55 / q_ang)) if q_ang > 0.55 else q_rot
		for i in count:
			if p_inv_mass[i] <= 0.0:
				continue
			var zi: int = p_zone[i]
			if zi == Zone.SIDE_HAIR or _is_rig_space_zone(zi):
				continue
			var rw := clampf(float(p_row[i]) / 3.0, 0.25, 1.0)
			var gain := 0.55 if zi == Zone.FRONT_BANG else (0.96 if zi == Zone.PONYTAIL else 0.80)
			var wdr := _z_wdamp_rot[zi]
			var ql := Quaternion.IDENTITY.slerp(q_use, gain * rw * (1.0 - wdr))
			p_pos[i] = ql * p_pos[i]
			p_prev[i] = ql * p_prev[i]

	if has_rig_cloth:
		var inv_arot: Basis = actor_xf.basis.inverse() * _prev_actor_xf.basis
		var qa_rot: Quaternion = inv_arot.get_rotation_quaternion().normalized()
		var qa_ang := qa_rot.get_angle()
		var do_rot := qa_ang > 0.0001
		var qa_use := (Quaternion.IDENTITY.slerp(qa_rot, minf(1.0, 0.55 / qa_ang)) if qa_ang > 0.55 else qa_rot) if do_rot else Quaternion.IDENTITY
		if has_wings:
			var wdr_w := _z_wdamp_rot[Zone.ARM_WING]
			for wi_s in _wing_cnt:
				for wi in range(_wing_starts[wi_s], _wing_ends[wi_s]):
					if p_inv_mass[wi] <= 0.0:
						p_pos[wi] = p_rest[wi]
						p_prev[wi] = p_rest[wi]
					elif do_rot:
						var rw := clampf(float(p_row[wi]) / 3.0, 0.25, 1.0)
						var ql := Quaternion.IDENTITY.slerp(qa_use, 0.88 * rw * (1.0 - wdr_w))
						p_pos[wi] = p_rest[wi] + ql * (p_pos[wi] - p_rest[wi])
						p_prev[wi] = p_rest[wi] + ql * (p_prev[wi] - p_rest[wi])
		if has_front:
			for fs in _front_cnt:
				var zf := _front_zones[fs]
				if skip_native_tie and zf == Zone.NECKTIE:
					continue
				var wdr_f := _z_wdamp_rot[zf]
				var g_f := 0.78 if zf == Zone.NECKTIE else 0.55
				for fi in range(_front_starts[fs], _front_ends[fs]):
					if p_inv_mass[fi] <= 0.0:
						p_pos[fi] = p_rest[fi]
						p_prev[fi] = p_rest[fi]
					elif do_rot:
						var rwf := clampf(float(p_row[fi]) / 3.0, 0.25, 1.0)
						var qlf := Quaternion.IDENTITY.slerp(qa_use, g_f * rwf * (1.0 - wdr_f))
						p_pos[fi] = p_rest[fi] + qlf * (p_pos[fi] - p_rest[fi])
						p_prev[fi] = p_rest[fi] + qlf * (p_prev[fi] - p_rest[fi])

	var head_inv := rig.get_bone_global_pose(head_bone).affine_inverse()
	_build_live_colliders(head_inv)

	var speed := (head_world.origin - previous.origin) / dt + root_velocity
	var accel_local := head_world.basis.inverse() * ((last_speed - speed) / dt).limit_length(42.0)
	var rel_air_l := head_world.basis.inverse() * (-speed).limit_length(12.0)
	var fall_speed := maxf(0.0, -speed.y - 0.35)
	var grav_delta := (grav_local - _last_grav_local) * float(params.gravity_scale)
	last_speed = speed
	_last_grav_local = grav_local
	previous = head_world

	var actor_speed := (actor_xf.origin - _prev_actor_xf.origin) / dt + root_velocity
	var actor_accel_rig := actor_xf.basis.inverse() * ((_last_actor_speed - actor_speed) / dt).limit_length(36.0)
	var actor_rel_air_rig := actor_xf.basis.inverse() * (-actor_speed).limit_length(12.0)
	_last_actor_speed = actor_speed
	_prev_actor_xf = actor_xf

	var az: float = deg_to_rad(float(params.get("wind_azimuth_deg", 20.0)))
	var el: float = deg_to_rad(float(params.get("wind_elevation_deg", 10.0)))
	var wdir := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el)).normalized()
	params["wind_dir"] = wdir
	var wside := wdir.cross(Vector3.UP)
	if wside.is_zero_approx():
		wside = Vector3.RIGHT
	wside = wside.normalized()
	var wdir_l := head_world.basis.inverse() * wdir
	var wside_l := head_world.basis.inverse() * wside
	var wdir_rig := actor_xf.basis.inverse() * wdir
	var wside_rig := actor_xf.basis.inverse() * wside
	var w_str := float(params.wind_strength)
	var gust_amp: float = float(params.get("wind_gust", 0.45))
	var wfreq: float = maxf(0.2, float(params.get("wind_freq", 4.2)))
	var wave: float = maxf(0.0, 0.72 + gust_amp * (0.72 * sin(_clock * wfreq) + 0.28 * cos(_clock * wfreq * 2.21)))
	last_wind_vec = wdir * w_str * wave * 9.2

	var accel_tail := Vector3(clampf(accel_local.x, -22.0, 22.0), clampf(accel_local.y * 0.36, -14.0, 10.0), clampf(accel_local.z, -22.0, 22.0))
	_z_bf[0] = accel_local * (1.35 * (1.0 - _z_wdamp_loc[0])) + grav_delta * 0.75 + grav_local * ((_z_grav[0] - 1.0) * 0.45)
	_z_bf[1] = accel_local * (1.35 * (1.0 - _z_wdamp_loc[1])) + grav_delta * 0.75 + grav_local * ((_z_grav[1] - 1.0) * 0.45)
	_z_bf[2] = accel_tail * (1.10 * (1.0 - _z_wdamp_loc[2])) + grav_delta * 0.65 + grav_local * ((_z_grav[2] - 1.0) * 0.45)
	_z_bf[3] = accel_local * (1.35 * (1.0 - _z_wdamp_loc[3])) + grav_delta * 0.75 + grav_local * ((_z_grav[3] - 1.0) * 0.45)
	_z_bf[4] = actor_accel_rig.limit_length(24.0) * (0.95 * (1.0 - _z_wdamp_loc[4])) + grav_rig * (0.68 * _z_grav[4])
	_z_bf[5] = actor_accel_rig.limit_length(24.0) * (0.90 * (1.0 - _z_wdamp_loc[5])) + grav_rig * (0.72 * _z_grav[5])
	_z_bf[6] = actor_accel_rig.limit_length(16.0) * (0.65 * (1.0 - _z_wdamp_loc[6])) + grav_rig * (0.28 * _z_grav[6])

	var base_phase := _clock * wfreq
	for di in _disabled_p_ids:
		p_pos[di] = p_rest[di]
		p_prev[di] = p_rest[di]
	var has_wind := w_str > 0.005
	for fi in _act_free_cnt:
		var i := _act_free_ids[fi]
		var z_i := p_zone[i]
		var is_rig_sp: bool = _is_rig_space_zone(z_i)
		var wk := _p_wind_k[i]
		var wind_i := Vector3.ZERO
		var w_wave := 0.0
		if has_wind and wk > 0.0:
			var phase := base_phase + _p_phase_off[i]
			w_wave = maxf(0.0, 0.72 + gust_amp * (0.65 * sin(phase) + 0.35 * cos(phase * 1.73)))
			if is_rig_sp:
				wind_i = (wdir_rig * w_wave + wside_rig * (0.32 * gust_amp * sin(phase * 1.23))) * (w_str * wk)
			else:
				wind_i = (wdir_l * w_wave + wside_l * (0.28 * gust_amp * sin(phase * 1.29))) * (w_str * wk)
				var tsk := _p_tail_sway_k[i]
				if tsk > 0.0:
					wind_i += wside_l * (w_str * tsk * cos(phase * 0.87 + float(maxi(p_tail_slot[i], 0)) * 0.91))
		var blk := _p_bang_lift_k[i]
		if blk > 0.0:
			var lift_drive := (w_str * _z_wind[z_i] * w_wave if (has_wind and wk > 0.0) else 0.0) + fall_speed * 0.90
			if lift_drive > 0.005:
				wind_i += (head_up_l * 0.82 + p_norm[i] * 0.42).normalized() * (lift_drive * blk)
		var total_force_i: Vector3 = _z_bf[z_i] + wind_i + (actor_rel_air_rig if is_rig_sp else rel_air_l) * _p_drag_k[i]
		var hk := _p_hang_k[i]
		if hk > 0.0:
			total_force_i += grav_local * hk
		_p_force[i] = total_force_i

	for _s in substeps:
		# 1. Precompiled Verlet integration over active free particles using per-tick force buffer.
		for fi in _act_free_cnt:
			var i := _act_free_ids[fi]
			var z_i := p_zone[i]
			var cur := p_pos[i]
			var vel := (cur - p_prev[i]) * (_z_step_keep[z_i] * (_z_slow_ratio[z_i] if _s == 0 else 1.0))
			var restore := (p_rest[i] - cur) * _p_restore_k[i]
			p_prev[i] = cur
			p_pos[i] = cur + vel + (_p_force[i] * (p_inv_mass[i] * _z_inv_mass_scale[z_i]) + restore) * _z_sub_dt2[z_i]

		# 2. Pre-weighted flat spring constraint iterations (Standard inside loop; Bend & Stretch once per substep).
		for _it in iters:
			if _all_std_limits_default:
				for li in _asl_cnt:
					var a := _asl_a[li]
					var b := _asl_b[li]
					var pa := p_pos[a]
					var pb := p_pos[b]
					var d := pb - pa
					var dl := d.length()
					if dl > 0.00001:
						var s := (dl - _asl_len[li]) / dl
						p_pos[a] = pa + d * (s * _asl_ka[li])
						p_pos[b] = pb - d * (s * _asl_kb[li])
			else:
				for li in _asl_cnt:
					var a := _asl_a[li]
					var b := _asl_b[li]
					var pa := p_pos[a]
					var pb := p_pos[b]
					var d := pb - pa
					var dl := d.length()
					if dl > 0.00001:
						var diff := dl - _asl_len[li]
						var lim_s := _asl_stretch_lim[li] if diff > 0.0 else _asl_comp_lim[li]
						var s := (diff * lim_s) / dl
						p_pos[a] = pa + d * (s * _asl_ka[li])
						p_pos[b] = pb - d * (s * _asl_kb[li])
		if _astitch_cnt > 0:
			for si in _astitch_cnt:
				var sa := _astitch_a[si]
				var sb := _astitch_b[si]
				var pa_s := p_pos[sa]
				var pb_s := p_pos[sb]
				var ds := pb_s - pa_s
				var dls := ds.length()
				if dls > 0.00001:
					var corr := ds * (((dls - _astitch_len[si]) * _astitch_k[si] * 0.5) / dls)
					if p_inv_mass[sa] > 0.0:
						p_pos[sa] = pa_s + corr
					if p_inv_mass[sb] > 0.0:
						p_pos[sb] = pb_s - corr
		if _s == substeps - 1:
			for bi in _abl_cnt:
				var a := _abl_a[bi]
				var b := _abl_b[bi]
				var pa := p_pos[a]
				var pb := p_pos[b]
				var d := pb - pa
				var dl := d.length()
				if dl > 0.00001:
					var s := (dl - _abl_len[bi]) / dl
					p_pos[a] = pa + d * (s * _abl_ka[bi])
					p_pos[b] = pb - d * (s * _abl_kb[bi])
		for ti in _atl_cnt:
			var idx := _atl_idx[ti]
			var p_i := p_pos[idx]
			var d := p_i - p_pos[_atl_anc[ti]]
			var dl2 := d.length_squared()
			if dl2 > _atl_max_l2[ti]:
				var dl := sqrt(dl2)
				p_pos[idx] = p_i - d * (((dl - _atl_max_l[ti]) * _atl_zs[ti]) / dl)

		# 2b. Alpha-locked temple guard on Side Hair & smooth relative anti-kink arc on Front Bangs.
		for s_sid in _side_strand_ids:
			var st_s: Dictionary = strands[s_sid]
			for rail_v in [st_s.left_ids, st_s.right_ids]:
				var rail: Array = rail_v
				var rcnt: int = rail.size()
				for k in rcnt:
					var id_lock := int(rail[k])
					if p_inv_mass[id_lock] <= 0.0:
						p_pos[id_lock] = p_rest[id_lock]
						p_prev[id_lock] = p_rest[id_lock]
				if rcnt >= 2:
					var tip_id := int(rail[rcnt - 1])
					var base_id := int(rail[rcnt - 2])
					var tip_lim := minf(p_max_dist[tip_id] * _z_range_scale[Zone.SIDE_HAIR], 0.014 * _z_side_scale if p_max_dist[tip_id] <= 0.0145 else p_max_dist[tip_id] * _z_side_scale)
					var rest_dir := (p_rest[tip_id] - p_rest[base_id]).normalized()
					var seg_l := p_rest[base_id].distance_to(p_rest[tip_id])
					var max_ang := deg_to_rad(12.0 * _z_side_scale if p_max_dist[tip_id] <= 0.0145 else lerpf(12.0, 28.0, clampf(tip_lim / 0.085, 0.0, 1.0)))
					var d_tip := _clamp_dir_cone(p_pos[tip_id] - p_pos[base_id], rest_dir, max_ang)
					var cand := p_pos[base_id] + d_tip * seg_l
					p_pos[tip_id] = p_rest[tip_id] + (cand - p_rest[tip_id]).limit_length(tip_lim)
		if _s == substeps - 1 and _z_enabled[Zone.FRONT_BANG] > 0.5 and _z_en_bend[Zone.FRONT_BANG] > 0.5:
			for b_sid in _bang_strand_ids:
				var st_b: Dictionary = strands[b_sid]
				_clamp_rail_arc(st_b.left_ids, _z_bang_rad, _z_bang_alpha, head_up_l)
				_clamp_rail_arc(st_b.right_ids, _z_bang_rad, _z_bang_alpha, head_up_l)

		# 3. Lean range+plane on intermediate substep; single collider pass + separation on final substep.
		if _s < substeps - 1:
			_project_range_and_plane(clearance)
			_project_ground_plane()
		else:
			_project_colliders_and_range(clearance, false, true)
			_separate_chain_groups(true, 4)
			_project_range_and_plane(clearance)
			_project_ponytail_arm_segments(_z_prad[Zone.PONYTAIL] if _tick_has_prad else 0.0, clearance)
			if has_wings:
				_project_wing_colliders(_z_prad[Zone.ARM_WING] if _tick_has_prad else 0.0)
			if has_front:
				_project_front_cloth_colliders(_tick_max_prad if _tick_has_prad else 0.0)
			_project_ground_plane()

	# 앞 플랩(EzFlap_L/R)이 완료된 직후, 네이티브 EzClothSolver + LayeredSpring으로 넥타이를 스텝한다.
	if skip_native_tie:
		if _z_enabled[Zone.NECKTIE] > 0.5:
			_step_native_necktie(dt, wdir_rig, wside_rig, w_str, gust_amp, base_phase, actor_rel_air_rig)
		else:
			# 비활성화 시 핀(row=0) 정점을 포함한 모든 넥타이 입자를 라이브 휴지 좌표에 고정해 오프 드리프트 0.0mm를 보장한다.
			for pid_off in _tie_p_ids:
				p_pos[pid_off] = p_rest[pid_off]
				p_prev[pid_off] = p_rest[pid_off]
			_tie_native_reset = true
			_tie_last_layered_stats = {}
			_tie_native_solve_us = 0.0

	for fi in _act_free_cnt:
		var i := _act_free_ids[fi]
		var d2 := p_pos[i].distance_squared_to(p_rest[i])
		var zi_pk := p_zone[i]
		if ground_plane_enabled:
			var clr_g := (p_pos[i].dot(_rg_n) - _rg_d) / _rg_inv_s if _is_rig_space_zone(zi_pk) else (p_pos[i].dot(_hg_n) - _hg_d) / _hg_inv_s
			if clr_g < _min_ground_clr_seen:
				_min_ground_clr_seen = clr_g
		if zi_pk == Zone.ARM_WING:
			if d2 > _wing_peak_seen_sq:
				_wing_peak_seen_sq = d2
				_wing_peak_seen = sqrt(d2)
			continue
		elif zi_pk == Zone.NECKTIE:
			if d2 > _tie_peak_seen_sq:
				_tie_peak_seen_sq = d2
				_tie_peak_seen = sqrt(d2)
			continue
		elif zi_pk == Zone.FRONT_FLAP:
			if d2 > _flap_peak_seen_sq:
				_flap_peak_seen_sq = d2
				_flap_peak_seen = sqrt(d2)
			continue
		var gap := p_pos[i].dot(p_norm[i]) - p_support[i]
		if gap < _min_gap_seen:
			_min_gap_seen = gap
		if d2 > _peak_seen_sq:
			_peak_seen_sq = d2
			_peak_seen = sqrt(d2)

	_apply_to_skeleton()
	_draw_debug(head_world)
	last_solve_us = Time.get_ticks_usec() - _t0

func _apply_to_skeleton() -> void:
	if not params.bone_mapping:
		return
	var head_pose := rig.get_bone_global_pose(head_bone)
	if _tail_tie_bone >= 0:
		rig.set_bone_global_pose(_tail_tie_bone, head_pose * _tail_tie_rest)
	for k in _bone_cnt:
		var f0 := _bone_f0[k]
		var f1 := _bone_f1[k]
		var l0 := p_pos[_bone_l0a[k]].lerp(p_pos[_bone_l0b[k]], f0)
		var r0 := p_pos[_bone_r0a[k]].lerp(p_pos[_bone_r0b[k]], f0)
		var l1 := p_pos[_bone_l1a[k]].lerp(p_pos[_bone_l1b[k]], f1)
		var r1 := p_pos[_bone_r1a[k]].lerp(p_pos[_bone_r1b[k]], f1)
		var c0 := 0.5 * (l0 + r0)
		var c1 := 0.5 * (l1 + r1)
		var rf: Basis = _bone_rf[k]
		var t_dir := (c1 - c0).normalized()
		if t_dir.is_zero_approx():
			t_dir = Vector3.DOWN
		var n_dir := (r0 - l0).cross(t_dir).normalized()
		if n_dir.is_zero_approx():
			n_dir = rf.z.normalized()
			if n_dir.is_zero_approx():
				n_dir = Vector3.BACK
		var s_dir := t_dir.cross(n_dir).normalized()
		var cur_basis := Basis(s_dir, t_dir, n_dir)
		var rot_b := cur_basis * rf.transposed()
		var pose := Transform3D(rot_b * _bone_rloc_b[k], c0 + rot_b * _bone_roff[k])
		if _bone_is_wing[k] == 1:
			rig.set_bone_global_pose(_bone_idx[k], pose)
		else:
			rig.set_bone_global_pose(_bone_idx[k], head_pose * pose)

func _zone_border_color(z: int, strand_id: int = -1) -> Color:
	if z == Zone.ARM_WING:
		return Color(0.56, 0.82, 1.0, 0.92)
	if z == Zone.NECKTIE:
		return Color("ffd166")
	if z == Zone.FRONT_FLAP:
		return Color("7ef2c9")
	if z == Zone.FRONT_BANG:
		return Color(1.0, 0.54, 0.68, 0.94)
	if z == Zone.SIDE_HAIR:
		return Color(0.32, 0.96, 0.66, 0.94)
	if z == Zone.PONYTAIL and strand_id >= 0:
		var slot := _tail_strand_ids.find(strand_id)
		var pal := [
			Color("38e8ff"), Color("5caeff"), Color("7f8cff"), Color("3cf2a8"), Color("9ef048"),
			Color("ffda47"), Color("ff9e42"), Color("ff6b78"), Color("f062d4"), Color("b37cff"),
			Color("7bf5ff"), Color("76e57b"), Color("ffc470"), Color("ff8ab3"), Color("c9a4ff"),
		]
		if slot >= 0 and slot < pal.size():
			var pc: Color = pal[slot]
			pc.a = 0.95
			return pc
	return Color(0.28, 0.95, 1.0, 0.92)

func _draw_debug(head_world: Transform3D) -> void:
	var show_sim := bool(params.debug_sim_mesh)
	var show_skel := bool(params.get("debug_skeleton", false))
	var show_hm := show_sim or show_stiff_overlay
	debug_mesh.visible = show_sim or show_stiff_overlay or params.debug_bones or show_skel or params.debug_colliders
	heatmap_mesh.visible = show_hm
	if not debug_mesh.visible:
		if _hm_imm.get_surface_count() > 0:
			_hm_imm.clear_surfaces()
		if _col_imm.get_surface_count() > 0:
			_col_imm.clear_surfaces()
		if _col_pts_imm.get_surface_count() > 0:
			_col_pts_imm.clear_surfaces()
		collider_mesh.visible = false
		col_pts_mesh.visible = false
		last_col_particle_stats = {"disabled": 0, "active": 0, "colliding": 0}
		return
	_imm.clear_surfaces()
	_hm_imm.clear_surfaces()
	_col_imm.clear_surfaces()
	_col_pts_imm.clear_surfaces()
	collider_mesh.visible = bool(params.debug_colliders)
	col_pts_mesh.visible = bool(params.debug_colliders)
	if not bool(params.debug_colliders):
		last_col_particle_stats = {"disabled": 0, "active": 0, "colliding": 0}
	if show_hm:
		_draw_solid_heatmap(head_world)
	if show_sim:
		_draw_particles(head_world)
	if params.debug_bones and _bone_cnt:
		_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		for index in _bone_idx:
			var parent := rig.get_bone_parent(index)
			if parent < 0:
				continue
			for endpoint in [parent, index]:
				_imm.surface_set_color(Color("ffbb55"))
				_imm.surface_add_vertex(rig.global_transform * rig.get_bone_global_pose(endpoint).origin)
		_imm.surface_end()
	if show_skel and rig:
		var rig_w := rig.global_transform
		var col_skel := Color("52d8ff")
		_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		for b in rig.get_bone_count():
			if _cloth_bone_set.has(b):
				continue
			var bn := rig.get_bone_name(b)
			if "Facial" in bn or "Eye" in bn or "Lid" in bn or "Brow" in bn or "Lip" in bn or "Cheek" in bn or "Jaw" in bn or "Tongue" in bn or "Teeth" in bn:
				continue
			var parent := rig.get_bone_parent(b)
			if parent < 0:
				continue
			_imm.surface_set_color(col_skel)
			_imm.surface_add_vertex(rig_w * rig.get_bone_global_pose(parent).origin)
			_imm.surface_set_color(col_skel)
			_imm.surface_add_vertex(rig_w * rig.get_bone_global_pose(b).origin)
		_imm.surface_end()
	if params.debug_colliders:
		_draw_colliders(head_world)

func _draw_particles(head_world: Transform3D) -> void:
	var rig_w := rig.global_transform
	var sel_z: int = int(NAME_TO_ZONE[selected_part]) if NAME_TO_ZONE.has(selected_part) else -1

	# Crisp rectangular quad borders and subtle shear diagonals (solid heatmap fills automatically; no vertex dots).
	_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	var col_shear := Color(1.0, 0.78, 0.35, 0.28)
	var col_coh := Color(1.0, 0.68, 0.25, 0.42)
	for li in _sl_cnt:
		var a := _sl_a[li]
		var b := _sl_b[li]
		var lkind := _sl_kind[li]
		var az := p_zone[a]
		var xf_l := rig_w if _is_rig_space_zone(az) else head_world
		var c: Color
		if lkind <= 1:
			c = _zone_border_color(az, p_strand_id[a])
		elif lkind == 2:
			c = col_shear
		else:
			c = col_coh
		if sel_z >= 0 and az != sel_z:
			c.a *= 0.22
		_imm.surface_set_color(c)
		_imm.surface_add_vertex(xf_l * p_pos[a])
		_imm.surface_set_color(c)
		_imm.surface_add_vertex(xf_l * p_pos[b])
	_imm.surface_end()

func _draw_solid_heatmap(head_world: Transform3D) -> void:
	if sim_quads.is_empty():
		return
	var rig_w := rig.global_transform
	var sel_z: int = int(NAME_TO_ZONE[selected_part]) if NAME_TO_ZONE.has(selected_part) else -1
	_hm_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for q in sim_quads:
		var qz: int = int(q.zone)
		var xf := rig_w if _is_rig_space_zone(qz) else head_world
		var dim: float = 0.28 if (sel_z >= 0 and qz != sel_z) else 1.0
		var ia: int = int(q.a)
		var ib: int = int(q.b)
		var ic: int = int(q.c)
		var id_q: int = int(q.d)
		var pa := xf * (p_pos[ia] + p_norm[ia] * 0.0025)
		var pb := xf * (p_pos[ib] + p_norm[ib] * 0.0025)
		var pc := xf * (p_pos[ic] + p_norm[ic] * 0.0025)
		var pd := xf * (p_pos[id_q] + p_norm[id_q] * 0.0025)
		var fn := (pb - pa).cross(pc - pa)
		fn = fn.normalized() if fn.length_squared() > 1e-10 else Vector3.UP
		var ca := _heatmap_color(_heatmap_value(ia), 1.0)
		var cb := _heatmap_color(_heatmap_value(ib), 1.0)
		var cc := _heatmap_color(_heatmap_value(ic), 1.0)
		var cd := _heatmap_color(_heatmap_value(id_q), 1.0)
		ca = Color(ca.r * dim, ca.g * dim, ca.b * dim, 1.0)
		cb = Color(cb.r * dim, cb.g * dim, cb.b * dim, 1.0)
		cc = Color(cc.r * dim, cc.g * dim, cc.b * dim, 1.0)
		cd = Color(cd.r * dim, cd.g * dim, cd.b * dim, 1.0)
		_hm_imm.surface_set_normal(fn); _hm_imm.surface_set_color(ca); _hm_imm.surface_add_vertex(pa)
		_hm_imm.surface_set_normal(fn); _hm_imm.surface_set_color(cb); _hm_imm.surface_add_vertex(pb)
		_hm_imm.surface_set_normal(fn); _hm_imm.surface_set_color(cc); _hm_imm.surface_add_vertex(pc)
		_hm_imm.surface_set_normal(fn); _hm_imm.surface_set_color(ca); _hm_imm.surface_add_vertex(pa)
		_hm_imm.surface_set_normal(fn); _hm_imm.surface_set_color(cc); _hm_imm.surface_add_vertex(pc)
		_hm_imm.surface_set_normal(fn); _hm_imm.surface_set_color(cd); _hm_imm.surface_add_vertex(pd)
	_hm_imm.surface_end()

func _draw_tapered_capsule_wire(wa: Vector3, wb: Vector3, ra: float, rb: float, col: Color) -> void:
	var axis := (wb - wa).normalized()
	if axis.is_zero_approx():
		axis = Vector3.UP
	var ref_up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
	var u := axis.cross(ref_up).normalized()
	var v := axis.cross(u).normalized()
	for dir_u in [u, -u, v, -v]:
		_imm.surface_set_color(col)
		_imm.surface_add_vertex(wa + dir_u * ra)
		_imm.surface_set_color(col)
		_imm.surface_add_vertex(wb + dir_u * rb)
	var segs := 14
	for pair in [[wa, ra, -axis], [wb, rb, axis]]:
		var c: Vector3 = pair[0]
		var rad: float = float(pair[1])
		var cap_dir: Vector3 = pair[2]
		for s in segs:
			var a0 := TAU * float(s) / float(segs)
			var a1 := TAU * float(s + 1) / float(segs)
			_imm.surface_set_color(col)
			_imm.surface_add_vertex(c + (u * cos(a0) + v * sin(a0)) * rad)
			_imm.surface_set_color(col)
			_imm.surface_add_vertex(c + (u * cos(a1) + v * sin(a1)) * rad)
		for side_vec in [u, v]:
			for s in 6:
				var a0 := PI * float(s) / 6.0
				var a1 := PI * float(s + 1) / 6.0
				_imm.surface_set_color(col)
				_imm.surface_add_vertex(c + (side_vec * cos(a0) + cap_dir * sin(a0)) * rad)
				_imm.surface_set_color(col)
				_imm.surface_add_vertex(c + (side_vec * cos(a1) + cap_dir * sin(a1)) * rad)

func _draw_sphere_wire(center_w: Vector3, rad: float, col: Color) -> void:
	var segs := 16
	for axes in [[Vector3.RIGHT, Vector3.UP], [Vector3.RIGHT, Vector3.BACK], [Vector3.UP, Vector3.BACK]]:
		var ax0: Vector3 = axes[0]
		var ax1: Vector3 = axes[1]
		for s in segs:
			var a0 := TAU * float(s) / float(segs)
			var a1 := TAU * float(s + 1) / float(segs)
			_imm.surface_set_color(col)
			_imm.surface_add_vertex(center_w + (ax0 * cos(a0) + ax1 * sin(a0)) * rad)
			_imm.surface_set_color(col)
			_imm.surface_add_vertex(center_w + (ax0 * cos(a1) + ax1 * sin(a1)) * rad)

# Godot 기본 앞면(시계 방향 CW) 기준 외곽 법선 방향이 일치하도록 삼각형을 정렬한다.
static func _push_col_tri_cw(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		p0: Vector3, p1: Vector3, p2: Vector3, n0: Vector3, n1: Vector3, n2: Vector3, col: Color) -> void:
	if (p1 - p0).cross(p2 - p0).dot(n0 + n1 + n2) > 0.0:
		verts.append_array([p0, p2, p1])
		norms.append_array([n0, n2, n1])
	else:
		verts.append_array([p0, p1, p2])
		norms.append_array([n0, n1, n2])
	cols.append_array([col, col, col])

# 솔리드 구체를 생성한다.
static func _add_solid_sphere_col(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		center: Vector3, radius: float, col: Color, radial_segs := 14, rings := 8) -> void:
	for ri in rings:
		var t0 := -0.5 * PI + PI * float(ri) / float(rings)
		var t1 := -0.5 * PI + PI * float(ri + 1) / float(rings)
		var y0 := sin(t0); var r0 := cos(t0)
		var y1 := sin(t1); var r1 := cos(t1)
		for si in radial_segs:
			var a0 := TAU * float(si) / float(radial_segs)
			var a1 := TAU * float(si + 1) / float(radial_segs)
			var n00 := Vector3(cos(a0) * r0, y0, sin(a0) * r0)
			var n01 := Vector3(cos(a1) * r0, y0, sin(a1) * r0)
			var n10 := Vector3(cos(a0) * r1, y1, sin(a0) * r1)
			var n11 := Vector3(cos(a1) * r1, y1, sin(a1) * r1)
			if ri > 0:
				_push_col_tri_cw(verts, norms, cols, center + n00 * radius, center + n10 * radius, center + n11 * radius, n00, n10, n11, col)
			if ri < rings - 1:
				_push_col_tri_cw(verts, norms, cols, center + n00 * radius, center + n11 * radius, center + n01 * radius, n00, n11, n01, col)

# 정확한 원뿔대 접선을 반영한 솔리드 테이퍼드 캡슐을 생성한다.
static func _add_solid_capsule_col(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		a: Vector3, b: Vector3, ra: float, rb: float, col: Color, radial_segs := 14, cap_rings := 4) -> void:
	var ab := b - a
	var dist := ab.length()
	if dist < 1e-4 or absf(ra - rb) >= dist - 1e-4:
		_add_solid_sphere_col(verts, norms, cols, a if ra >= rb else b, maxf(ra, rb), col, radial_segs, cap_rings * 2)
		return
	var axis := ab / dist
	var ref_up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
	var u := axis.cross(ref_up).normalized()
	var v := axis.cross(u).normalized()
	var sin_a := clampf((ra - rb) / dist, -0.98, 0.98)
	var cos_a := sqrt(maxf(0.0, 1.0 - sin_a * sin_a))
	var theta_seam := asin(sin_a)
	var rap := PackedVector3Array(); var ran := PackedVector3Array()
	var rbp := PackedVector3Array(); var rbn := PackedVector3Array()
	rap.resize(radial_segs); ran.resize(radial_segs)
	rbp.resize(radial_segs); rbn.resize(radial_segs)
	for si in radial_segs:
		var ang := TAU * float(si) / float(radial_segs)
		var radial := u * cos(ang) + v * sin(ang)
		var n := (radial * cos_a + axis * sin_a).normalized()
		rap[si] = a + n * ra; ran[si] = n
		rbp[si] = b + n * rb; rbn[si] = n
	for si in radial_segs:
		var sj := (si + 1) % radial_segs
		_push_col_tri_cw(verts, norms, cols, rap[si], rbp[si], rbp[sj], ran[si], rbn[si], rbn[sj], col)
		_push_col_tri_cw(verts, norms, cols, rap[si], rbp[sj], rap[sj], ran[si], rbn[sj], ran[sj], col)
	for ri in cap_rings:
		var t0 := -0.5 * PI + (theta_seam + 0.5 * PI) * float(ri) / float(cap_rings)
		var t1 := -0.5 * PI + (theta_seam + 0.5 * PI) * float(ri + 1) / float(cap_rings)
		for si in radial_segs:
			var ang0 := TAU * float(si) / float(radial_segs)
			var ang1 := TAU * float(si + 1) / float(radial_segs)
			var r0 := u * cos(ang0) + v * sin(ang0)
			var r1 := u * cos(ang1) + v * sin(ang1)
			var n00 := (r0 * cos(t0) + axis * sin(t0)).normalized()
			var n01 := (r1 * cos(t0) + axis * sin(t0)).normalized()
			var n10 := (r0 * cos(t1) + axis * sin(t1)).normalized()
			var n11 := (r1 * cos(t1) + axis * sin(t1)).normalized()
			if ri > 0:
				_push_col_tri_cw(verts, norms, cols, a + n00 * ra, a + n10 * ra, a + n11 * ra, n00, n10, n11, col)
			_push_col_tri_cw(verts, norms, cols, a + n00 * ra, a + n11 * ra, a + n01 * ra, n00, n11, n01, col)
	for ri in cap_rings:
		var t0 := theta_seam + (0.5 * PI - theta_seam) * float(ri) / float(cap_rings)
		var t1 := theta_seam + (0.5 * PI - theta_seam) * float(ri + 1) / float(cap_rings)
		for si in radial_segs:
			var ang0 := TAU * float(si) / float(radial_segs)
			var ang1 := TAU * float(si + 1) / float(radial_segs)
			var r0 := u * cos(ang0) + v * sin(ang0)
			var r1 := u * cos(ang1) + v * sin(ang1)
			var n00 := (r0 * cos(t0) + axis * sin(t0)).normalized()
			var n01 := (r1 * cos(t0) + axis * sin(t0)).normalized()
			var n10 := (r0 * cos(t1) + axis * sin(t1)).normalized()
			var n11 := (r1 * cos(t1) + axis * sin(t1)).normalized()
			_push_col_tri_cw(verts, norms, cols, b + n00 * rb, b + n10 * rb, b + n11 * rb, n00, n10, n11, col)
			if ri < cap_rings - 1:
				_push_col_tri_cw(verts, norms, cols, b + n00 * rb, b + n11 * rb, b + n01 * rb, n00, n11, n01, col)

# 6면 솔리드 OBB 박스를 생성한다.
static func _add_solid_obb_col(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		xf_w: Transform3D, half: Vector3, col: Color) -> void:
	var c := [
		xf_w * Vector3(-half.x, -half.y, -half.z),
		xf_w * Vector3(half.x, -half.y, -half.z),
		xf_w * Vector3(half.x, half.y, -half.z),
		xf_w * Vector3(-half.x, half.y, -half.z),
		xf_w * Vector3(-half.x, -half.y, half.z),
		xf_w * Vector3(half.x, -half.y, half.z),
		xf_w * Vector3(half.x, half.y, half.z),
		xf_w * Vector3(-half.x, half.y, half.z),
	]
	var faces := [
		[4, 5, 6, 7, Vector3.BACK],
		[1, 0, 3, 2, Vector3.FORWARD],
		[5, 1, 2, 6, Vector3.RIGHT],
		[0, 4, 7, 3, Vector3.LEFT],
		[7, 6, 2, 3, Vector3.UP],
		[0, 1, 5, 4, Vector3.DOWN],
	]
	for f in faces:
		var nw := (xf_w.basis * (f[4] as Vector3)).normalized()
		var p0: Vector3 = c[int(f[0])]; var p1: Vector3 = c[int(f[1])]
		var p2: Vector3 = c[int(f[2])]; var p3: Vector3 = c[int(f[3])]
		_push_col_tri_cw(verts, norms, cols, p0, p1, p2, nw, nw, nw, col)
		_push_col_tri_cw(verts, norms, cols, p0, p2, p3, nw, nw, nw, col)

# 3D 파티클 마커용 솔리드 정팔면체를 생성한다.
static func _add_solid_oct_col(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		center: Vector3, r: float, col: Color) -> void:
	var top := center + Vector3(0.0, r, 0.0)
	var bot := center + Vector3(0.0, -r, 0.0)
	var ring := [
		center + Vector3(r, 0.0, 0.0),
		center + Vector3(0.0, 0.0, r),
		center + Vector3(-r, 0.0, 0.0),
		center + Vector3(0.0, 0.0, -r),
	]
	for si in 4:
		var a: Vector3 = ring[si]
		var b: Vector3 = ring[(si + 1) % 4]
		var nu := ((a + b + top) / 3.0 - center).normalized()
		var nd := ((a + b + bot) / 3.0 - center).normalized()
		_push_col_tri_cw(verts, norms, cols, top, a, b, nu, nu, nu, col)
		_push_col_tri_cw(verts, norms, cols, bot, b, a, nd, nd, nd, col)

func _draw_colliders(head_world: Transform3D) -> void:
	var rig_w := rig.global_transform
	var col_body := Color(0.95, 0.54, 0.19, 1.0)
	var col_leg := Color(0.91, 0.43, 0.27, 1.0)
	var col_box := Color(0.84, 0.50, 0.24, 1.0)
	var col_ground := Color(0.16, 0.42, 0.46, 1.0)
	var col_pt_dis := Color(0.45, 0.51, 0.60, 1.0)
	var col_pt_act := Color(0.14, 0.96, 0.72, 1.0)
	var col_pt_hit := Color(1.0, 0.14, 0.18, 1.0)
	var col_ring := Color(1.0, 0.88, 0.16, 1.0)

	var col_v := PackedVector3Array(); var col_n := PackedVector3Array(); var col_c := PackedColorArray()
	var pt_v := PackedVector3Array(); var pt_n := PackedVector3Array(); var pt_c := PackedColorArray()
	var head_c_w := head_world * _head_sph_center

	# 1) 후두부 솔리드 구체 충돌체.
	if _has_head_sphere:
		_add_solid_sphere_col(col_v, col_n, col_c, head_c_w, _h_head_r + 0.0015, col_body)

	# 2) 가슴 솔리드 구체 충돌체 2개.
	var chest_w: Array[Vector3] = []
	for si in _chest_cnt:
		var cw := rig_w * _rchest_c[si]
		chest_w.append(cw)
		_add_solid_sphere_col(col_v, col_n, col_c, cw, _chest_r + 0.0015, col_body)

	# 3) 팔 4 + 다리 4 + 목 1 솔리드 테이퍼드 캡슐 충돌체.
	var leg_end := _arm_cap_cnt + _leg_cap_cnt
	var cap_aw: Array[Vector3] = []; var cap_bw: Array[Vector3] = []
	for ci in _rcap_cnt:
		var ca := rig_w * _rcap_a[ci]
		var cb := rig_w * _rcap_b[ci]
		cap_aw.append(ca); cap_bw.append(cb)
		var c_draw := col_leg if (ci >= _arm_cap_cnt and ci < leg_end) else col_body
		_add_solid_capsule_col(col_v, col_n, col_c, ca, cb, _rcap_ra[ci] + 0.0015, _rcap_rb[ci] + 0.0015, c_draw)

	# 4) 상체 솔리드 OBB 박스 충돌체 2개.
	var box_xfw: Array[Transform3D] = []; var box_invw: Array[Transform3D] = []
	for bi in _box_cnt:
		var xf_w := rig_w * _rbox_xf[bi]
		box_xfw.append(xf_w)
		box_invw.append(xf_w.affine_inverse())
		_add_solid_obb_col(col_v, col_n, col_c, xf_w, _rbox_half[bi] + Vector3(0.0015, 0.0015, 0.0015), col_box)

	# 5) 솔리드 바닥 평면 쿼드 및 격자선.
	var y_g := ground_plane_y_world()
	if ground_plane_enabled:
		var cx := rig_w.origin.x
		var cz := rig_w.origin.z
		var half := 0.78
		var yg_s := y_g - 0.002
		var p0 := Vector3(cx - half, yg_s, cz - half)
		var p1 := Vector3(cx + half, yg_s, cz - half)
		var p2 := Vector3(cx + half, yg_s, cz + half)
		var p3 := Vector3(cx - half, yg_s, cz + half)
		_push_col_tri_cw(col_v, col_n, col_c, p0, p1, p2, Vector3.UP, Vector3.UP, Vector3.UP, col_ground)
		_push_col_tri_cw(col_v, col_n, col_c, p0, p2, p3, Vector3.UP, Vector3.UP, Vector3.UP, col_ground)

	if not col_v.is_empty():
		_col_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in col_v.size():
			_col_imm.surface_set_normal(col_n[i])
			_col_imm.surface_set_color(col_c[i])
			_col_imm.surface_add_vertex(col_v[i])
		_col_imm.surface_end()

	# 6) 3상태 시뮬레이션 파티클 분류(비활성 회색 -> 활성 민트 -> 충돌중 적색 + 금색 접촉 링).
	var dis_pos := PackedVector3Array()
	var act_pos := PackedVector3Array()
	var hit_pos := PackedVector3Array()
	var hit_nrm := PackedVector3Array()
	for i in p_pos.size():
		if p_inv_mass[i] <= 0.0:
			continue
		var zi := p_zone[i]
		var is_rig_sp := _is_rig_space_zone(zi)
		var wp := (rig_w if is_rig_sp else head_world) * p_pos[i]
		if zi >= _z_enabled.size() or _z_enabled[zi] <= 0.5:
			dis_pos.append(wp)
			continue
		var pad := maxf(0.004, _z_prad[zi]) + 0.006
		var is_hit := false
		var best_sd := INF
		var best_n := Vector3.UP
		if _has_head_sphere and not is_rig_sp:
			var dh := wp - head_c_w
			var dist_h := dh.length()
			var sd_h := dist_h - (_h_head_r + pad)
			if sd_h < best_sd:
				best_sd = sd_h
				best_n = (dh / dist_h) if dist_h > 1e-6 else Vector3.UP
			if sd_h <= 0.0:
				is_hit = true
		for si in chest_w.size():
			var dc := wp - chest_w[si]
			var dist_c := dc.length()
			var sd_c := dist_c - (_chest_r + pad)
			if sd_c < best_sd:
				best_sd = sd_c
				best_n = (dc / dist_c) if dist_c > 1e-6 else Vector3.UP
			if sd_c <= 0.0:
				is_hit = true
		for ci in _rcap_cnt:
			var ca := cap_aw[ci]
			var cb := cap_bw[ci]
			var ab := cb - ca
			var ab2 := ab.length_squared()
			var tc := clampf((wp - ca).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
			var cp := ca + ab * tc
			var rad := _rcap_ra[ci] + (_rcap_rb[ci] - _rcap_ra[ci]) * tc
			var dp := wp - cp
			var dist_p := dp.length()
			var sd_p := dist_p - (rad + pad)
			if sd_p < best_sd:
				best_sd = sd_p
				best_n = (dp / dist_p) if dist_p > 1e-6 else Vector3.UP
			if sd_p <= 0.0:
				is_hit = true
		for bi in _box_cnt:
			var h := _rbox_half[bi]
			var lp := box_invw[bi] * wp
			var cl := Vector3(clampf(lp.x, -h.x, h.x), clampf(lp.y, -h.y, h.y), clampf(lp.z, -h.z, h.z))
			var dl := lp - cl
			var dl_len := dl.length()
			var sd_b := dl_len - pad
			if dl_len < 1e-5:
				var dx := h.x - absf(lp.x); var dy := h.y - absf(lp.y); var dz := h.z - absf(lp.z)
				sd_b = -minf(dx, minf(dy, dz)) - pad
				if sd_b < best_sd:
					best_sd = sd_b
					var ln := Vector3(signf(lp.x), 0.0, 0.0) if (dx <= dy and dx <= dz) else (Vector3(0.0, signf(lp.y), 0.0) if dy <= dz else Vector3(0.0, 0.0, signf(lp.z)))
					best_n = (box_xfw[bi].basis * ln).normalized()
				is_hit = true
			else:
				if sd_b < best_sd:
					best_sd = sd_b
					best_n = (box_xfw[bi].basis * (dl / dl_len)).normalized()
				if sd_b <= 0.0:
					is_hit = true
		if ground_plane_enabled:
			var sd_g := wp.y - (y_g + pad)
			if sd_g < best_sd:
				best_sd = sd_g
				best_n = Vector3.UP
			if sd_g <= 0.0:
				is_hit = true
		if is_hit:
			hit_pos.append(wp)
			hit_nrm.append(best_n)
		else:
			act_pos.append(wp)

	for p in dis_pos:
		_add_solid_oct_col(pt_v, pt_n, pt_c, p, 0.0042, col_pt_dis)
	for p in act_pos:
		_add_solid_oct_col(pt_v, pt_n, pt_c, p, 0.0068, col_pt_act)
	for hi in hit_pos.size():
		_add_solid_oct_col(pt_v, pt_n, pt_c, hit_pos[hi], 0.0105, col_pt_hit)

	if not pt_v.is_empty():
		_col_pts_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in pt_v.size():
			_col_pts_imm.surface_set_normal(pt_n[i])
			_col_pts_imm.surface_set_color(pt_c[i])
			_col_pts_imm.surface_add_vertex(pt_v[i])
		_col_pts_imm.surface_end()

	last_col_particle_stats = {
		"disabled": dis_pos.size(),
		"active": act_pos.size(),
		"colliding": hit_pos.size(),
	}

	# 바닥 격자선 + 충돌 중 파티클 접촉 강조 링(depth test off).
	if ground_plane_enabled or not hit_pos.is_empty():
		_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		if ground_plane_enabled:
			var y_gl := y_g + 0.002
			var cx := rig_w.origin.x
			var cz := rig_w.origin.z
			var half := 0.78
			var divs := 8
			var step := (half * 2.0) / float(divs)
			var col_grid := Color(0.20, 0.94, 0.78, 0.58)
			var col_border := Color(0.32, 1.0, 0.84, 0.95)
			var col_norm := Color(0.45, 1.0, 0.88, 0.98)
			for gi in range(divs + 1):
				var off := -half + step * float(gi)
				var lc := col_border if (gi == 0 or gi == divs) else col_grid
				_imm.surface_set_color(lc); _imm.surface_add_vertex(Vector3(cx - half, y_gl, cz + off))
				_imm.surface_set_color(lc); _imm.surface_add_vertex(Vector3(cx + half, y_gl, cz + off))
				_imm.surface_set_color(lc); _imm.surface_add_vertex(Vector3(cx + off, y_gl, cz - half))
				_imm.surface_set_color(lc); _imm.surface_add_vertex(Vector3(cx + off, y_gl, cz + half))
			_imm.surface_set_color(col_norm); _imm.surface_add_vertex(Vector3(cx - 0.08, y_gl, cz))
			_imm.surface_set_color(col_norm); _imm.surface_add_vertex(Vector3(cx + 0.08, y_gl, cz))
			_imm.surface_set_color(col_norm); _imm.surface_add_vertex(Vector3(cx, y_gl, cz - 0.08))
			_imm.surface_set_color(col_norm); _imm.surface_add_vertex(Vector3(cx, y_gl, cz + 0.08))
			var tip := Vector3(cx, y_gl + 0.14, cz)
			_imm.surface_set_color(col_norm); _imm.surface_add_vertex(Vector3(cx, y_gl, cz))
			_imm.surface_set_color(col_norm); _imm.surface_add_vertex(tip)
			for hp in [Vector3(0.025, -0.035, 0.0), Vector3(-0.025, -0.035, 0.0), Vector3(0.0, -0.035, 0.025), Vector3(0.0, -0.035, -0.025)]:
				_imm.surface_set_color(col_norm); _imm.surface_add_vertex(tip)
				_imm.surface_set_color(col_norm); _imm.surface_add_vertex(tip + hp)
		for hi in hit_pos.size():
			var hp := hit_pos[hi]
			var hn := hit_nrm[hi].normalized() if hit_nrm[hi].length_squared() > 1e-8 else Vector3.UP
			var ref_up := Vector3.UP if absf(hn.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
			var u := hn.cross(ref_up).normalized() * 0.0145
			var v := hn.cross(u).normalized() * 0.0145
			for s in 10:
				var a0 := TAU * float(s) / 10.0
				var a1 := TAU * float(s + 1) / 10.0
				_imm.surface_set_color(col_ring); _imm.surface_add_vertex(hp + u * cos(a0) + v * sin(a0))
				_imm.surface_set_color(col_ring); _imm.surface_add_vertex(hp + u * cos(a1) + v * sin(a1))
			_imm.surface_set_color(col_ring); _imm.surface_add_vertex(hp)
			_imm.surface_set_color(col_ring); _imm.surface_add_vertex(hp + hn * 0.021)
		_imm.surface_end()

func set_ground_plane(world_y: float, enabled := true) -> void:
	ground_plane_y = world_y
	ground_plane_enabled = enabled
	_has_explicit_ground_plane = true

func has_ground_plane() -> bool:
	return ground_plane_enabled

func ground_plane_y_world() -> float:
	return ground_plane_y if _has_explicit_ground_plane else (rig.global_transform.origin.y if rig else 0.0)

func min_ground_clearance_mm() -> float:
	return (_min_ground_clr_seen * 1000.0) if _min_ground_clr_seen < 900.0 else 9999.0

func arm_collider_count() -> int:
	return _arm_cap_cnt

func shoulder_sphere_count() -> int:
	return 0

func chest_sphere_count() -> int:
	return _chest_cnt

func torso_box_count() -> int:
	return _box_cnt

func leg_collider_count() -> int:
	return _leg_cap_cnt

func has_head_sphere() -> bool:
	return _has_head_sphere

func has_head_tapered_capsule() -> bool:
	return false

func has_neck_capsule() -> bool:
	return _neck_cap_idx >= 0

func wing_bone_count() -> int:
	return _wing_bone_cnt

func wing_peak_motion_mm() -> float:
	return _wing_peak_seen * 1000.0

func tie_bone_count() -> int:
	return _tie_bone_cnt

func flap_bone_count() -> int:
	return _flap_bone_cnt

func tie_peak_motion_mm() -> float:
	return _tie_peak_seen * 1000.0

func flap_peak_motion_mm() -> float:
	return _flap_peak_seen * 1000.0

func min_tie_front_clearance_mm() -> float:
	return _tie_min_front_clr * 1000.0

func min_flap_front_clearance_mm() -> float:
	return _flap_min_front_clr * 1000.0

# --- 이브 넥타이 네이티브 EzClothSolver + LayeredSpring 연동 구현 ---

func _is_native_tie_active() -> bool:
	return use_native_necktie and _tie_cloth != null and not _tie_p_ids.is_empty()

# 런타임/A-B 벤치마크용: 네이티브 넥타이 솔버 ON/OFF 전환 (OFF 시 기존 GDScript 경로 복귀).
func set_use_native_necktie(enabled: bool) -> void:
	if use_native_necktie == enabled:
		return
	use_native_necktie = enabled
	if enabled and not _tie_p_ids.is_empty():
		_tie_native_dirty = true
		_tie_native_reset = true
	else:
		_tie_last_layered_stats = {}
		_tie_native_solve_us = 0.0
	_sim_cache_dirty = true

# 런타임/A-B 벤치마크용: 넥타이 LayeredSpring(가슴 백킹 + 앞 플랩 분리) ON/OFF 전환.
func set_necktie_layered_enabled(enabled: bool) -> void:
	necktie_layered_enabled = enabled
	if _tie_cloth != null:
		if enabled:
			_bind_tie_layered_links()
		else:
			_tie_cloth.clear_layered_links()
			_tie_last_layered_stats = {}

func tie_layered_stats() -> Dictionary:
	# 매 틱 Dictionary를 생성하지 않고 조회 시점에만 네이티브 통계를 지연 조회한다.
	if _is_native_tie_active() and necktie_layered_enabled and _z_enabled[Zone.NECKTIE] > 0.5:
		return _tie_cloth.read_layered_stats()
	return _tie_last_layered_stats.duplicate(true)

func tie_native_solve_us() -> float:
	return _tie_native_solve_us

# 넥타이(2열 x 5행 = 10입자) 및 앞 플랩(EzFlap_L/R 각 2열 x 5행) 정점 인덱스와 삼각형 위상을 수집한다.
func _collect_necktie_native_ids() -> void:
	_tie_p_ids.clear()
	_tie_flap_p_ids.clear()
	_tie_chest_tris = PackedInt32Array()
	_tie_flap_tris = PackedInt32Array()
	if _tie_strand_ids.is_empty():
		return
	var st_t: Dictionary = strands[_tie_strand_ids[0]]
	var l_ids: Array = st_t.left_ids
	var r_ids: Array = st_t.right_ids
	var rows := mini(l_ids.size(), r_ids.size())
	if rows < 2:
		return
	for r in rows:
		_tie_p_ids.append(int(l_ids[r]))
		_tie_p_ids.append(int(r_ids[r]))
	_tie_chest_tris = NativeCloth.grid_indices(2, rows)

	var v_off := 0
	for fsid in _flap_strand_ids:
		var st_f: Dictionary = strands[fsid]
		var fl: Array = st_f.left_ids
		var fr: Array = st_f.right_ids
		var frows := mini(fl.size(), fr.size())
		if frows < 2:
			continue
		for r in frows:
			_tie_flap_p_ids.append(int(fl[r]))
			_tie_flap_p_ids.append(int(fr[r]))
		var tris := NativeCloth.grid_indices(2, frows)
		for ti in tris.size():
			_tie_flap_tris.append(tris[ti] + v_off)
		v_off += frows * 2

# 애니메이션 중 재빌드되어도 바인드 포즈가 일그러지지 않도록 휴지 좌표로 참조 버퍼를 구성한다.
func _build_tie_ref_positions(use_bind_pose: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n_tie := _tie_p_ids.size()
	var n_flap := _tie_flap_p_ids.size()
	out.resize(n_tie + n_flap)
	for k in n_tie:
		var pid := _tie_p_ids[k]
		if use_bind_pose and rig:
			var g_rest := rig.get_bone_global_rest(p_anchor_bone[pid])
			var pt := g_rest * p_anchor_local[pid]
			var nrm := (g_rest.basis * p_anchor_norm_local[pid]).normalized()
			if nrm.is_zero_approx():
				nrm = p_norm[pid]
			out[k] = pt - nrm * p_front_allow_back[pid]
		else:
			out[k] = p_rest[pid] - p_live_norm[pid] * p_front_allow_back[pid]
	for k in n_flap:
		var fid := _tie_flap_p_ids[k]
		if use_bind_pose and rig:
			out[n_tie + k] = rig.get_bone_global_rest(p_anchor_bone[fid]) * p_anchor_local[fid]
		else:
			out[n_tie + k] = p_pos[fid]
	return out

# 매 프레임 라이브 내곽 참조 버퍼(_tie_ref_live)를 제자리(in-place) 갱신해 힙 할당을 제거한다.
func _fill_tie_ref_live() -> void:
	var n_tie := _tie_p_ids.size()
	var n_flap := _tie_flap_p_ids.size()
	var total := n_tie + n_flap
	if _tie_ref_live.size() != total:
		_tie_ref_live.resize(total)
	for k in n_tie:
		var pid := _tie_p_ids[k]
		_tie_ref_live[k] = p_rest[pid] - p_live_norm[pid] * p_front_allow_back[pid]
	for k in n_flap:
		var fid := _tie_flap_p_ids[k]
		_tie_ref_live[n_tie + k] = p_pos[fid]

# 넥타이 네이티브 솔버에 이중 내곽 레이어(0: 가슴/슈트 백킹, 1: 라이브 앞 플랩)를 바인딩한다.
func _bind_tie_layered_links() -> void:
	if _tie_cloth == null or _tie_p_ids.is_empty():
		return
	var ref_bind := _build_tie_ref_positions(true)
	var n_tie := _tie_p_ids.size()
	var n_flap := _tie_flap_p_ids.size()
	var chest_pts := ref_bind.slice(0, n_tie)
	# 레이어 0: 가슴/슈트 윤곽 백킹 시트 (offset=0)
	_tie_cloth.bind_layered_external(chest_pts, _tie_chest_tris, {
		"minGapCm": 0.35,
		"minGapFloorCm": 0.20,
		"restGapRatio": 0.75,
		"maxBindDistCm": 10.0,
		"stiffness": 0.95,
		"outwardHint": Vector3(0.0, 0.0, 1.0),
		"clampToRestGap": true,
		"append": false,
		"innerVertexOffset": 0,
	})
	# 레이어 1: 앞 플랩 L(외곽)/R(하단) (offset=n_tie) - 상단 칼라 입자의 충돌성 과결합을 피하기 위해 12.0cm 범위 유지.
	if n_flap >= 4 and _tie_flap_tris.size() >= 6:
		var flap_pts := ref_bind.slice(n_tie, n_tie + n_flap)
		_tie_cloth.bind_layered_external(flap_pts, _tie_flap_tris, {
			"minGapCm": 0.60,
			"minGapFloorCm": 0.30,
			"restGapRatio": 0.70,
			"maxBindDistCm": 12.0,
			"stiffness": 0.95,
			"outwardHint": Vector3(0.0, 0.0, 1.0),
			"clampToRestGap": true,
			"append": true,
			"innerVertexOffset": n_tie,
		})

# 최신 alpha/루트 잠금/물리 파라미터를 반영해 넥타이 네이티브 EzClothSolver를 (재)구성한다.
func _rebuild_native_necktie() -> bool:
	_tie_native_dirty = false
	if _tie_p_ids.is_empty() or not NativeCloth.available():
		_tie_cloth = null
		return false
	var n := _tie_p_ids.size()
	var rest_bind := PackedVector3Array()
	var weights := PackedFloat32Array()
	var travel_cm := PackedFloat32Array()
	rest_bind.resize(n)
	weights.resize(n)
	travel_cm.resize(n)
	var pp: Dictionary = part_params.get(Zone.NECKTIE, params)
	var rs := maxf(0.05, float(pp.get("local_range_scale", params.local_range_scale)))
	var en_range := bool(pp.get("enable_local_range", true))
	var lr_max_cm := float(pp.get("local_range_max_cm", -1.0))
	for k in n:
		var pid := _tie_p_ids[k]
		var g_rest := rig.get_bone_global_rest(p_anchor_bone[pid]) if rig else Transform3D.IDENTITY
		rest_bind[k] = g_rest * p_anchor_local[pid]
		var locked := p_inv_mass[pid] <= 0.0
		if locked:
			weights[k] = 0.0
			travel_cm[k] = 0.0
		else:
			var rc := _p_range_curve[pid] if pid < _p_range_curve.size() else 1.0
			var lim_m := minf(p_max_dist[pid] * rs * rc, 0.24) if en_range else 0.24
			if lr_max_cm >= 0.0:
				lim_m = minf(lim_m, lr_max_cm * 0.01)
			weights[k] = clampf(maxf(1.0 - p_vtx_stiff[pid], p_t[pid]), 0.12, 1.0)
			travel_cm[k] = maxf(lim_m, 0.005) * 100.0
	var tris := NativeCloth.grid_indices(2, n / 2)
	var cfg := {
		"travelCm": travel_cm,
		"particleMass": maxf(0.1, float(pp.get("particle_mass", 15.0))),
		"particleRadius": clampf(float(pp.get("particle_radius", 0.0)), 0.0, 5.0),
		"particleFriction": clampf(float(pp.get("particle_friction", 0.2)), 0.0, 1.0),
		"enableStandard": bool(pp.get("enable_standard", true)),
		"enableStretch": bool(pp.get("enable_stretch", true)),
		"enableBend": bool(pp.get("enable_bend", true)),
		"standardStiffness": clampf(float(pp.get("stiffness", 0.72)), 0.0, 1.0),
		"stretchStiffness": clampf(float(pp.get("stretch_stiffness", 0.80)), 0.0, 1.0),
		"bendStiffness": clampf(float(pp.get("bend_stiffness", 0.14)), 0.0, 1.0),
		"allowedStretch": clampf(float(pp.get("allowed_stretch", 0.04)), 0.0, 0.5),
		"damping": clampf(float(pp.get("damping", 0.045)), 0.0, 1.0),
		"stiffness": clampf(float(pp.get("local_range_stiffness", 0.12)) * 0.15, 0.0, 1.0),
		"worldDampingLocation": clampf(float(pp.get("world_damp_loc", 0.0)), 0.0, 1.0),
		"worldDampingRotation": clampf(float(pp.get("world_damp_rot", 0.0)), 0.0, 1.0),
		"targetFramerate": 60.0,
		"useFixedTimeStep": false,
		"subSteps": clampi(int(params.substeps), 1, 4),
		"particleWidth": 8,
		"fixedVertexAlpha": 10,
	}
	var nc := NativeCloth.new()
	if not nc.configure(rest_bind, tris, weights, cfg):
		_tie_cloth = null
		return false
	_tie_cloth = nc
	if necktie_layered_enabled:
		_bind_tie_layered_links()
	_tie_native_reset = true
	return true

# 리그 공간(rig space)에서 넥타이 네이티브 EzClothSolver + LayeredSpring을 1프레임 전진시킨다.
func _step_native_necktie(dt: float, wdir_rig: Vector3, wside_rig: Vector3, w_str: float, gust_amp: float, base_phase: float, actor_rel_air_rig: Vector3) -> void:
	if _tie_cloth == null:
		return
	var n := _tie_p_ids.size()
	if _tie_targets.size() != n:
		_tie_targets.resize(n)
	var wind_sum := Vector3.ZERO
	var drag_sum := Vector3.ZERO
	var free_cnt := 0
	for k in n:
		var pid := _tie_p_ids[k]
		_tie_targets[k] = p_rest[pid]
		if p_inv_mass[pid] <= 0.0:
			continue
		free_cnt += 1
		var wk := _p_wind_k[pid]
		if w_str > 0.005 and wk > 0.0:
			var ph := base_phase + _p_phase_off[pid]
			var ww := maxf(0.0, 0.72 + gust_amp * (0.65 * sin(ph) + 0.35 * cos(ph * 1.73)))
			wind_sum += (wdir_rig * ww + wside_rig * (0.32 * gust_amp * sin(ph * 1.23))) * (w_str * wk)
		drag_sum += actor_rel_air_rig * _p_drag_k[pid]
	var inv_free := 1.0 / float(maxi(1, free_cnt))
	_tie_cloth.acceleration = _z_bf[Zone.NECKTIE] + (wind_sum + drag_sum) * inv_free

	# 가슴 구체 + 팔/다리 테이퍼 캡슐을 재사용 배열에 채워 리그 공간 그대로 전달(오리진 불일치 방지를 위해 frame=IDENTITY).
	var leg_end := _arm_cap_cnt + _leg_cap_cnt
	var shape_cnt := _chest_cnt + leg_end
	if _tie_shapes.size() != shape_cnt:
		_tie_shapes.resize(shape_cnt)
		for idx_s in shape_cnt:
			_tie_shapes[idx_s] = [Vector3.ZERO, Vector3.ZERO, 0.0, 0.0]
	var s_cursor := 0
	for si in _chest_cnt:
		var sc: Array = _tie_shapes[s_cursor]
		sc[0] = _rchest_c[si]; sc[1] = _rchest_c[si]; sc[2] = _chest_r; sc[3] = _chest_r
		s_cursor += 1
	for ci in leg_end:
		var cc: Array = _tie_shapes[s_cursor]
		cc[0] = _rcap_a[ci]; cc[1] = _rcap_b[ci]; cc[2] = _rcap_ra[ci]; cc[3] = _rcap_rb[ci]
		s_cursor += 1

	if necktie_layered_enabled:
		_fill_tie_ref_live()
		_tie_cloth.update_layered_reference(_tie_ref_live)

	var t0 := Time.get_ticks_usec()
	var ok := _tie_cloth.step(_tie_targets, Transform3D.IDENTITY, _tie_shapes, dt, _tie_native_reset)
	_tie_native_solve_us = float(Time.get_ticks_usec() - t0)
	_tie_native_reset = false
	if not ok:
		return

	var next_pts := _tie_cloth.points
	var en_range := _z_en_range[Zone.NECKTIE] > 0.5
	var rs := _z_range_scale[Zone.NECKTIE]
	var use_rc := _has_range_curve
	var pad_w := maxf(0.004, _z_prad[Zone.NECKTIE])
	var col_pad := _tick_max_prad if _tick_has_prad else 0.0
	for k in n:
		var pid := _tie_p_ids[k]
		if p_inv_mass[pid] <= 0.0:
			p_pos[pid] = p_rest[pid]
			p_prev[pid] = p_rest[pid]
			continue
		var cur := next_pts[k]
		# 극단 역풍 시 상부 가슴 곡면 진입을 방지하기 위해 기존 토르소 OBB 전방 편향 투영을 경량 적용한다.
		if _box_cnt > 0 and cur.x >= _r_torso_min.x and cur.x <= _r_torso_max.x and cur.y >= _r_torso_min.y and cur.y <= _r_torso_max.y and cur.z >= _r_torso_min.z and cur.z <= _r_torso_max.z:
			for bi in _box_cnt:
				var h := _rbox_half[bi]
				var ex := h.x + col_pad; var ey := h.y + col_pad; var ez := h.z + col_pad
				var lp: Vector3 = _rbox_inv[bi] * cur
				if absf(lp.x) < ex and absf(lp.y) < ey and absf(lp.z) < ez:
					var dx := ex - absf(lp.x); var dy := ey - absf(lp.y); var dz := ez - absf(lp.z)
					if dz <= dx and dz <= dy:
						lp.z = ez if lp.z >= -0.025 else -ez
					elif dx <= dy:
						lp.x = -ex if lp.x < 0.0 else ex
					else:
						lp.y = -ey if lp.y < 0.0 else ey
					cur = _rbox_xf[bi] * lp
		if en_range:
			var lim := p_max_dist[pid] * rs
			if use_rc:
				lim *= _p_range_curve[pid]
			var off := cur - p_rest[pid]
			if off.length_squared() > lim * lim:
				cur = p_rest[pid] + off.limit_length(lim)
		if ground_plane_enabled:
			var clr_g := (cur.dot(_rg_n) - _rg_d) / _rg_inv_s
			if clr_g < pad_w:
				cur += _rg_n * ((pad_w - clr_g) * _rg_inv_s)
				clr_g = pad_w
			if clr_g < _min_ground_clr_seen:
				_min_ground_clr_seen = clr_g
		p_prev[pid] = p_pos[pid]
		p_pos[pid] = cur
		var d2_tie := cur.distance_squared_to(p_rest[pid])
		if d2_tie > _tie_peak_seen_sq:
			_tie_peak_seen_sq = d2_tie
			_tie_peak_seen = sqrt(d2_tie)
		var clr := (cur - p_rest[pid]).dot(p_live_norm[pid]) - (-p_front_allow_back[pid])
		_tie_min_front_clr = minf(_tie_min_front_clr, clr)

# 독립 기하 계측: GDScript / Native OFF / Native ON 동일 기준으로 넥타이↔가슴 백킹 및 앞 플랩 최소 간격과 역전 수를 측정한다.
func measure_tie_layer_clearance_mm() -> Dictionary:
	if _tie_p_ids.is_empty():
		return {"chest_min_mm": 0.0, "chest_inv": 0, "flap_min_mm": 0.0, "flap_inv": 0, "total_inv": 0, "min_mm": 0.0}
	_fill_tie_ref_live()
	var ref_live := _tie_ref_live
	var n_tie := _tie_p_ids.size()
	var chest_min := INF
	var chest_inv := 0
	var flap_min := INF
	var flap_inv := 0
	for k in n_tie:
		var pid := _tie_p_ids[k]
		if p_inv_mass[pid] <= 0.0:
			continue
		var pt := p_pos[pid]
		var hint := p_live_norm[pid]
		# 가슴/슈트 백킹 삼각형 중 최근접점 부호 거리 측정
		var best_c_d2 := INF
		var best_c_gap := INF
		for ti in range(0, _tie_chest_tris.size(), 3):
			var a := ref_live[_tie_chest_tris[ti]]
			var b := ref_live[_tie_chest_tris[ti + 1]]
			var c := ref_live[_tie_chest_tris[ti + 2]]
			var fn := (b - a).cross(c - a)
			if fn.length_squared() <= 1e-12:
				continue
			var nrm := fn.normalized()
			if nrm.dot(hint) < 0.0:
				nrm = -nrm
			var q := _closest_point_on_tri(pt, a, b, c)
			var d2 := pt.distance_squared_to(q)
			if d2 < best_c_d2:
				best_c_d2 = d2
				best_c_gap = (pt - q).dot(nrm)
		if best_c_d2 < 0.01:
			chest_min = minf(chest_min, best_c_gap * 1000.0)
			if best_c_gap < -0.0001:
				chest_inv += 1
		# 라이브 앞 플랩 삼각형 중 최근접점 부호 거리 측정
		var best_f_d2 := INF
		var best_f_gap := INF
		for ti in range(0, _tie_flap_tris.size(), 3):
			var a := ref_live[n_tie + _tie_flap_tris[ti]]
			var b := ref_live[n_tie + _tie_flap_tris[ti + 1]]
			var c := ref_live[n_tie + _tie_flap_tris[ti + 2]]
			var fn := (b - a).cross(c - a)
			if fn.length_squared() <= 1e-12:
				continue
			var nrm := fn.normalized()
			if nrm.dot(hint) < 0.0:
				nrm = -nrm
			var q := _closest_point_on_tri(pt, a, b, c)
			var d2 := pt.distance_squared_to(q)
			if d2 < best_f_d2:
				best_f_d2 = d2
				best_f_gap = (pt - q).dot(nrm)
		if best_f_d2 < 0.0144:
			flap_min = minf(flap_min, best_f_gap * 1000.0)
			if best_f_gap < -0.0001:
				flap_inv += 1
	var cm := chest_min if chest_min < 1e8 else 0.0
	var fm := flap_min if flap_min < 1e8 else 0.0
	return {
		"chest_min_mm": cm,
		"chest_inv": chest_inv,
		"flap_min_mm": fm,
		"flap_inv": flap_inv,
		"total_inv": chest_inv + flap_inv,
		"min_mm": minf(cm, fm) if (chest_min < 1e8 and flap_min < 1e8) else (cm if chest_min < 1e8 else fm),
	}

static func _closest_point_on_tri(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return a
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	var denom := 1.0 / (va + vb + vc)
	return a + ab * (vb * denom) + ac * (vc * denom)

func ponytail_chain_count() -> int:
	var n := 0
	for st in strands:
		if int(st.zone) == Zone.PONYTAIL:
			n += 1
	return n

func ponytail_root_drift_mm() -> float:
	var mx := 0.0
	if rig and head_bone >= 0 and _tail_tie_bone >= 0:
		var head_inv := rig.get_bone_global_pose(head_bone).affine_inverse()
		var tie_local := head_inv * rig.get_bone_global_pose(_tail_tie_bone)
		mx = maxf(mx, tie_local.origin.distance_to(_tail_tie_rest.origin) * 1000.0)
	for i in p_pos.size():
		if p_zone[i] == Zone.PONYTAIL and p_row[i] == 0:
			mx = maxf(mx, p_pos[i].distance_to(p_rest[i]) * 1000.0)
	return mx

func ponytail_min_chain_sep_mm() -> float:
	if _tail_strand_ids.size() < 2:
		return 0.0
	var min_d := 9999.0
	for i in _tail_strand_ids.size():
		var sa: Dictionary = strands[_tail_strand_ids[i]]
		var la: Array = sa.left_ids
		var ra: Array = sa.right_ids
		for j in range(i + 1, _tail_strand_ids.size()):
			var sb: Dictionary = strands[_tail_strand_ids[j]]
			var lb: Array = sb.left_ids
			var rb: Array = sb.right_ids
			var rows := mini(int(sa.rows), int(sb.rows))
			var start_r := 3 if _tail_strand_ids.size() > 10 else 2
			for r in range(start_r, rows):
				var ca := 0.5 * (p_pos[int(la[r])] + p_pos[int(ra[r])])
				var cb := 0.5 * (p_pos[int(lb[r])] + p_pos[int(rb[r])])
				min_d = minf(min_d, ca.distance_to(cb) * 1000.0)
	return min_d if min_d < 9000.0 else 0.0

func ponytail_chain_independence_mm() -> float:
	if _tail_strand_ids.size() < 2:
		return 0.0
	var disps: Array[Vector3] = []
	for sid in _tail_strand_ids:
		var st: Dictionary = strands[sid]
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		var c_cur := 0.5 * (p_pos[int(l_ids[-1])] + p_pos[int(r_ids[-1])])
		var c_rest := 0.5 * (p_rest[int(l_ids[-1])] + p_rest[int(r_ids[-1])])
		disps.append(c_cur - c_rest)
	var mx := 0.0
	for i in disps.size():
		for j in range(i + 1, disps.size()):
			mx = maxf(mx, disps[i].distance_to(disps[j]) * 1000.0)
	return mx

func inter_chain_link_count() -> int:
	var n := 0
	for lk in standard_links:
		if int(lk.kind) == 3:
			n += 1
	return n

func min_ponytail_arm_clearance() -> float:
	var min_c := 99.0
	for i in p_pos.size():
		if p_zone[i] != Zone.PONYTAIL or p_row[i] < 1:
			continue
		for ci in _arm_cap_cnt:
			var t := clampf((p_pos[i] - _hcap_a[ci]).dot(_hcap_ab[ci]) * _hcap_inv_l2[ci], 0.0, 1.0)
			var cp := _hcap_a[ci] + _hcap_ab[ci] * t
			var r := _hcap_ra[ci] + _hcap_dr[ci] * t
			min_c = minf(min_c, p_pos[i].distance_to(cp) - r)
	return min_c

func min_ponytail_arm_segment_clearance() -> float:
	var min_c := 99.0
	for sid in _tail_strand_ids:
		var st: Dictionary = strands[sid]
		for rail_v in [st.left_ids, st.right_ids]:
			var rail: Array = rail_v
			for r in range(1, rail.size() - 1):
				var p1 := p_pos[int(rail[r])]
				var p2 := p_pos[int(rail[r + 1])]
				for ci in _arm_cap_cnt:
					var ca := _hcap_a[ci]
					var cb := _hcap_b[ci]
					var uv := _closest_seg_seg(p1, p2, ca, cb)
					var ps := p1.lerp(p2, uv.x)
					var pc := ca + _hcap_ab[ci] * uv.y
					var rad := _hcap_ra[ci] + _hcap_dr[ci] * uv.y
					min_c = minf(min_c, ps.distance_to(pc) - rad)
	return min_c

func max_bang_joint_bend_deg() -> float:
	var mx := 0.0
	for st in strands:
		if int(st.zone) != Zone.FRONT_BANG:
			continue
		for rail in [st.left_ids, st.right_ids]:
			var cnt: int = rail.size()
			var prev_q := Quaternion.IDENTITY
			for r in range(cnt - 1):
				var pa := int(rail[r])
				var pb := int(rail[r + 1])
				var rd := (p_rest[pb] - p_rest[pa]).normalized()
				var d_cur := (p_pos[pb] - p_pos[pa]).normalized()
				var ref_d := prev_q * rd
				var ang := rad_to_deg(acos(clampf(d_cur.dot(ref_d.normalized()), -1.0, 1.0)))
				mx = maxf(mx, ang)
				prev_q = Quaternion(rd, d_cur)
	return mx

func max_bang_lift_y_mm() -> float:
	var mx := -999.0
	for st in strands:
		if int(st.zone) != Zone.FRONT_BANG:
			continue
		for rail in [st.left_ids, st.right_ids]:
			var tip_id := int(rail[-1])
			mx = maxf(mx, (p_pos[tip_id].y - p_rest[tip_id].y) * 1000.0)
	return mx if mx > -900.0 else 0.0

func bang_chain_count() -> int:
	return _bang_strand_ids.size()

func bang_layer_counts() -> Dictionary:
	var n_in := 0
	var n_out := 0
	for sid in _bang_strand_ids:
		if str(_bang_layers.get(sid, "out")) == "in":
			n_in += 1
		else:
			n_out += 1
	return {"in": n_in, "out": n_out}

func side_chain_count() -> int:
	return _side_strand_ids.size()

func bang_parting_sep_mm() -> float:
	if _bang_strand_ids.size() < 2:
		return 0.0
	var disps: Array[Vector3] = []
	for sid in _bang_strand_ids:
		var st: Dictionary = strands[sid]
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		var c_cur := 0.5 * (p_pos[int(l_ids[-1])] + p_pos[int(r_ids[-1])])
		var c_rest := 0.5 * (p_rest[int(l_ids[-1])] + p_rest[int(r_ids[-1])])
		disps.append(c_cur - c_rest)
	var mx := 0.0
	for i in disps.size():
		for j in range(i + 1, disps.size()):
			mx = maxf(mx, disps[i].distance_to(disps[j]) * 1000.0)
	return mx

func max_side_root_disp_mm() -> float:
	var mx := 0.0
	for i in p_pos.size():
		if p_zone[i] == Zone.SIDE_HAIR and p_row[i] == 0:
			mx = maxf(mx, p_pos[i].distance_to(p_rest[i]) * 1000.0)
	return mx

func bang_vtx_alpha_stats() -> Dictionary:
	var rsum := 0.0
	var tsum := 0.0
	var cnt := 0
	var min_a := 1.0
	var max_a := 0.0
	for st in strands:
		if int(st.zone) != Zone.FRONT_BANG:
			continue
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		if l_ids.size() < 2 or r_ids.size() < 2:
			continue
		rsum += 0.5 * (p_vtx_stiff[int(l_ids[0])] + p_vtx_stiff[int(r_ids[0])])
		tsum += 0.5 * (p_vtx_stiff[int(l_ids[-1])] + p_vtx_stiff[int(r_ids[-1])])
		for pid in st.particles:
			var a := p_vtx_stiff[int(pid)]
			min_a = minf(min_a, a)
			max_a = maxf(max_a, a)
		cnt += 1
	if cnt == 0:
		return {"sampled": false, "root_avg": 0.0, "tip_avg": 0.0, "min_a": 0.0, "max_a": 0.0}
	return {
		"sampled": _vtx_alpha_sampled,
		"root_avg": snappedf(rsum / float(cnt), 0.001),
		"tip_avg": snappedf(tsum / float(cnt), 0.001),
		"min_a": snappedf(min_a, 0.001),
		"max_a": snappedf(max_a, 0.001),
	}

func bang_motion_profile_mm() -> Dictionary:
	var r1 := 0.0
	var tip := 0.0
	var cnt := 0
	for st in strands:
		if int(st.zone) != Zone.FRONT_BANG:
			continue
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		if l_ids.size() < 3 or r_ids.size() < 3:
			continue
		r1 += 0.5 * (p_pos[int(l_ids[1])].distance_to(p_rest[int(l_ids[1])]) + p_pos[int(r_ids[1])].distance_to(p_rest[int(r_ids[1])])) * 1000.0
		tip += 0.5 * (p_pos[int(l_ids[-1])].distance_to(p_rest[int(l_ids[-1])]) + p_pos[int(r_ids[-1])].distance_to(p_rest[int(r_ids[-1])])) * 1000.0
		cnt += 1
	if cnt == 0:
		return {"row1_mm": 0.0, "tip_mm": 0.0}
	return {"row1_mm": r1 / float(cnt), "tip_mm": tip / float(cnt)}

func quad_quality_stats() -> Dictionary:
	if not _cached_quad_stats.is_empty():
		return _cached_quad_stats
	return _compute_quad_quality_stats()

func _compute_quad_quality_stats() -> Dictionary:
	var min_cols := 99
	var two_col := 0
	var max_dy_err := 0.0
	for st in strands:
		var cols: int = int(st.cols)
		min_cols = mini(min_cols, cols)
		if cols >= 2:
			two_col += 1
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		var dys: Array[float] = []
		var dy_sum := 0.0
		for r in range(l_ids.size() - 1):
			var c0 := 0.5 * (p_rest[int(l_ids[r])] + p_rest[int(r_ids[r])])
			var c1 := 0.5 * (p_rest[int(l_ids[r + 1])] + p_rest[int(r_ids[r + 1])])
			var dy := c0.distance_to(c1)
			dys.append(dy)
			dy_sum += dy
		var mean_dy := dy_sum / maxf(1.0, float(dys.size()))
		for dy in dys:
			max_dy_err = maxf(max_dy_err, absf(dy - mean_dy) / maxf(1e-4, mean_dy))
	var ang_sum := 0.0
	var ang_cnt := 0
	for q in sim_quads:
		var pa := p_rest[int(q.a)]
		var pb := p_rest[int(q.b)]
		var pc := p_rest[int(q.c)]
		var pd := p_rest[int(q.d)]
		for corners in [[pa, pb, pd], [pb, pc, pa], [pc, pd, pb], [pd, pa, pc]]:
			var v1 := ((corners[1] as Vector3) - (corners[0] as Vector3)).normalized()
			var v2 := ((corners[2] as Vector3) - (corners[0] as Vector3)).normalized()
			ang_sum += rad_to_deg(acos(clampf(v1.dot(v2), -1.0, 1.0)))
			ang_cnt += 1
	return {
		"quad_count": sim_quads.size(),
		"min_cols": 0 if min_cols == 99 else min_cols,
		"two_col_cards": two_col,
		"max_dy_err": snappedf(max_dy_err, 0.0001),
		"avg_corner_deg": snappedf(ang_sum / maxf(1.0, float(ang_cnt)), 0.05),
	}

func particle_count() -> int:
	return p_pos.size()

func link_count() -> int:
	return standard_links.size() + bend_links.size() + stretch_links.size()

func bone_count() -> int:
	return _total_bones

# Compatibility aliases for verify_hair.gd
func vertex_count() -> int:
	return 0

func active_vertex_count() -> int:
	return p_pos.size()

func chain_node_count() -> int:
	return _total_bones

func min_face_gap() -> float:
	return _min_gap_seen

func peak_motion() -> float:
	return _peak_seen

func audit_errors() -> int:
	var errs := 0
	var clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)
	for i in p_pos.size():
		var p := p_pos[i]
		if not p.is_finite():
			errs += 1
			continue
		if p_inv_mass[i] <= 0.0:
			continue
		var zi := p_zone[i]
		var en_range := bool(part_params[zi].get("enable_local_range", true)) if part_params.has(zi) else bool(params.get("enable_local_range", true))
		var rs := maxf(0.05, float(part_params[zi].local_range_scale)) if part_params.has(zi) else maxf(0.05, float(params.local_range_scale))
		var rc := _p_range_curve[i] if i < _p_range_curve.size() else 1.0
		var grounded_rest := false
		if ground_plane_enabled:
			var is_rig_a := _is_rig_space_zone(zi)
			var gn_a := _rg_n if is_rig_a else _hg_n
			var gd_a := _rg_d if is_rig_a else _hg_d
			var inv_sa := _rg_inv_s if is_rig_a else _hg_inv_s
			var clr_g_a := (p.dot(gn_a) - gd_a) / inv_sa
			var rest_clr_g := (p_rest[i].dot(gn_a) - gd_a) / inv_sa
			var pad_w_a := maxf(0.004, _z_prad[zi])
			if clr_g_a < -0.002:
				errs += 1
			if clr_g_a < pad_w_a + 0.004 and rest_clr_g < pad_w_a:
				grounded_rest = true
		var d := p - p_rest[i]
		if not grounded_rest and en_range and d.length() > p_max_dist[i] * rs * rc + 0.0025:
			errs += 1
		if not _is_rig_space_zone(zi) and p.dot(p_norm[i]) - p_support[i] < clearance - 0.0001:
			errs += 1
	return errs
