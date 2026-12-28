extends RefCounted
## Data-only tuning and authored geometry for the Countess Shogun showcase.

const DEFAULT_GROUP_CURVE := {
	"fixed_end": 0.10,
	"free_start": 0.56,
	"mid_x": 0.34,
	"mid_y": 0.42,
	"free_floor": 0.20,
}
const DEFAULT_SPRING_CURVE := {
	"root_y": 1.0,
	"mid_x": 0.5,
	"mid_y": 1.0,
	"tip_y": 1.0,
}
const SPRING_CURVE_KEYS := ["standard_curve", "stretch_curve", "bend_curve", "stitch_curve", "local_range_curve", "collision_curve"]
const HAIR_BONES := 10
const HAIR_TOP := 1.63
const DEFAULT_SEGMENTS := 4
const DEFAULT_COLLIDER_RADIUS_SCALE := 1.0
const BASE_GRAVITY := Vector3(0.0, -9.81, 0.0)
const WIND := {"deadzone": 0.005, "acceleration_scale": 2.2, "base_pulse": 0.75, "gust_sine": 0.65, "gust_cosine": 0.35, "frequency_ratio": 1.63}
const COLLIDER_PICK := {"ray_length": 100.0, "max_shape_radius": 2.0, "axis_epsilon": 0.000001}
const WAIST_CUT := {"min_span_px": 2.0, "tolerance_scale": 0.09, "tolerance_min_px": 4.0, "tolerance_max_px": 14.0, "edge_epsilon": 0.0001, "merge_epsilon": 0.001, "fraction_epsilon": 0.0001, "full_epsilon": 0.9999}

const PANEL_CHAINS := [
	{"pattern": "shoulderpad_%02d_SHOGUN_l", "start": 2, "end": 5, "width": 0.102, "kind": "armor"},
	{"pattern": "shoulderpad_%02d_SHOGUN_r", "start": 2, "end": 5, "width": 0.102, "kind": "armor"},
	{"pattern": "shoulderpad_tassleA_%02d_SHOGUN_l", "start": 1, "end": 2, "width": 0.012, "kind": "tassel"},
	{"pattern": "shoulderpad_tassleB_%02d_SHOGUN_l", "start": 1, "end": 2, "width": 0.012, "kind": "tassel"},
	{"pattern": "shoulderpad_tassleA_%02d_SHOGUN_r", "start": 1, "end": 2, "width": 0.012, "kind": "tassel"},
	{"pattern": "shoulderpad_tassleB_%02d_SHOGUN_r", "start": 1, "end": 2, "width": 0.012, "kind": "tassel"},
	{"pattern": "hip_flap_%02d_SHOGUN_l", "start": 1, "end": 3, "width": 0.065, "kind": "armor"},
	{"pattern": "hip_flap_%02d_SHOGUN_r", "start": 1, "end": 3, "width": 0.065, "kind": "armor"},
	{"pattern": "loincloth_fr_SHOGUN_%02d", "start": 1, "end": 6, "width": 0.075, "kind": "armor"},
	{"pattern": "loincloth_bk_SHOGUN_%02d", "start": 1, "end": 4, "width": 0.085, "kind": "armor"},
]
const PANEL_TIP_EXTENSIONS := {"fr": 0.126, "bk": 0.098}
# Front simulation panel tapers away from the inner thighs at bind time.
const PANEL_FIT := {
	"loincloth_fr": {"offset": Vector3(0,0,0.087), "width_scale": 0.84, "center_contacts": true},
	"loincloth_bk": {"offset": Vector3.ZERO, "width_scale": 1.0, "center_contacts": false},
}
const LOIN_TUNING := {
	"damping": 0.32, "particle_friction": 0.08, "particle_radius": 0.35,
	"world_damp_rot": 0.82, "world_damp_loc": 0.82, "local_range_stiffness": 0.09,
}
const LOIN_PASSES := 2
const PANEL_LOCAL_RANGE_FACTORS := {"armor": 22.0, "tassel": 62.0, "hair": 62.0}
const LAYER_WAIST_OPTIONS := {
	"minGapCm": 0.8,
	"minGapFloorCm": 0.35,
	"restGapRatio": 0.70,
	"maxBindDistCm": 14.0,
	"stiffness": 0.92,
	"clampToRestGap": true,
}
const LAYER_TASSEL_OPTIONS := {
	"minGapCm": 0.6,
	"minGapFloorCm": 0.30,
	"restGapRatio": 0.65,
	"maxBindDistCm": 18.0,
	"stiffness": 0.88,
	"clampToRestGap": true,
}

const ACTOR_DATA := {
	"json": "res://local/paragon_characters/countess_shogun.json",
	"motion": "res://local/paragon_motions/countess.motion.json",
	"manifest": "res://local/paragon_textures/countess_shogun/materials.json",
	"texture_dir": "res://local/paragon_textures/countess_shogun",
	"pck_cache": "user://shogun.pck",
	"tear_sections": ["M02_Upperbody", "M01_lowerbody", "M16_WaistCloth", "M00_ShogunHeadShoulder"],
	"hair_sections": ["M09_Hair", "M12_Hair_under_back", "M13_Hair_under_sides"],
	"clip_labels": ["대기", "질주", "공격"],
	"clip_keys": ["Idle_Relaxed", "Sprint_Fwd", "Primary_Attack_A_Normal"],
	"wind_params": preload("common.gd").DEFAULT_WIND,
}
const SHOGUN_CLOAK_DEFAULTS := {
	"distanceRootBand": 1.0,
	"travelCapCm": 10.0,
	"damping": 0.97,
}

const DEFAULT_GROUP_VALUES := {
	"enabled": true, "enable_standard": true, "enable_stretch": true, "enable_bend": true,
	"enable_stitch": false, "enable_local_range": true, "enable_collision": true,
	"collision_active": 1.0, "stiffness": 0.90, "lateral_stiffness": 1.0, "shear_stiffness": 1.0,
	"stretch_limit": 1.0, "compression_limit": 1.0, "standard_use_substep": false,
	"stretch_stiffness": 1.0, "allowed_stretch": 0.045, "stretch_rigid_factor": 0.0,
	"stretch_use_substep": false, "bend_stiffness": 0.16, "bend_curvature": 1.0,
	"bend_flatness": 0.0, "bend_max_angle_deg": 180.0, "bend_use_substep": false,
	"stitch_stiffness": 0.0, "allowed_stitch_distance": 0.05, "stitch_use_substep": false,
	"damping": 0.055, "particle_friction": 0.28, "particle_radius": 0.45,
	"world_damp_loc": 0.28, "world_damp_rot": 0.28, "local_range_scale": 1.0,
	"local_range_max_cm": -1.0, "local_range_stiffness": 0.016,
	"use_min_normal_dist": false, "min_normal_dist": -0.04, "use_max_normal_dist": false,
	"max_normal_dist": 0.25, "normal_stiffness": 1.0, "pin_mode": 0,
	"fixed_vertex_alpha": 10, "top_pin_band": 0.10, "particle_mass": 15.0,
	"double_sided": true, "dummy_bone_length": 0.0, "limit_angle": 180.0,
	"use_mesh_topology": true, "use_substep_collidable": true, "use_fixed_timestep": true,
	"target_framerate": 60.0, "teleport_velocity": 1500.0, "reset_after_teleport": true,
	"slow_motion_factor": 1.0, "use_blend_translation": false,
	"min_translation_blend": 0.0, "max_translation_blend": 1.0, "simulation_method": 0,
	"iterations": 3, "substeps": 3, "gravity_scale": 1.0, "wind_scale": 1.0,
	"use_alpha_curve": false,
}

static func panel_group_defaults(kind: String) -> Dictionary:
	var values := DEFAULT_GROUP_VALUES.duplicate(true)
	if kind == "armor":
		values.stiffness = 0.99
		values.allowed_stretch = 0.012
		values.bend_stiffness = 0.96
		values.damping = 0.11
		values.particle_radius = 0.7
	values.alpha_curve = DEFAULT_GROUP_CURVE.duplicate(true)
	for key in SPRING_CURVE_KEYS:
		values[key] = DEFAULT_SPRING_CURVE.duplicate(true)
	values.root_bones = []
	return values
