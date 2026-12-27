extends RefCounted
## Data-only defaults for legacy showcase viewers and their solver templates.

const SPARROW_ALPHA_PRESETS := [
	{"label": "Default (Soft Flow)", "pin_end": 0.10, "mid_t": 0.34, "mid_alpha": 0.58, "free_start": 0.56, "max_alpha": 0.80},
	{"label": "Ultra Soft / Flowing", "pin_end": 0.10, "mid_t": 0.22, "mid_alpha": 0.92, "free_start": 0.36, "max_alpha": 1.00},
	{"label": "Medium / Balanced", "pin_end": 0.10, "mid_t": 0.46, "mid_alpha": 0.34, "free_start": 0.80, "max_alpha": 0.54},
	{"label": "Stiff / Heavy", "pin_end": 0.10, "mid_t": 0.55, "mid_alpha": 0.14, "free_start": 0.92, "max_alpha": 0.32},
]
const SPARROW_STRAP := {
	"width": 3,
	"half_width": 0.025,
	"dummy_cm": 6.0,
	"limit_angle": 135.0,
	"floor_sphere_radius": 40.0,
	"collider_radius_scale": 1.0,
	"hair_half_width": 0.010,
	"hair_travel_cm": 45.0,
	"cloth_travel_cm": 28.0,
	"root_rows_fraction": 0.4,
	"hair_distance_rows": 1,
	"gravity_hair": -540.0,
	"gravity_cloth": -740.0,
	"hair": {
		"standardStiffness": 0.90, "stretchStiffness": 0.82, "bendStiffness": 0.07,
		"damping": 0.022, "stiffness": 0.010,
		"worldDampingLocation": 0.10, "worldDampingRotation": 0.12,
		"allowedStretch": 0.04, "particleRadius": 0.8, "particleFriction": 0.05,
	},
	"cloth": {
		"standardStiffness": 0.88, "stretchStiffness": 0.72, "bendStiffness": 0.18,
		"damping": 0.06, "stiffness": 0.015,
		"worldDampingLocation": 0.25, "worldDampingRotation": 0.25,
		"allowedStretch": 0.06, "particleRadius": 1.0, "particleFriction": 0.25,
	},
	"enableStretch": true, "enableBend": true, "fixedVertexAlpha": 10,
	"subSteps": 3, "targetFramerate": 60, "useFixedTimeStep": true,
}
const SPARROW_VIEWER_SPRINGS := {
	"standardStiffness": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.72},
	"stretchStiffness": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.45},
	"allowedStretch": {"min": 0.0, "max": 0.50, "step": 0.01, "default": 0.14},
	"bendStiffness": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.08},
	"distanceMinNormalCm": {"min": -5.0, "max": 10.0, "step": 0.25, "default": 0.0},
	"distanceNormalStiffness": {"min": 0.0, "max": 1.0, "step": 0.05, "default": 1.0},
	"distanceMaxNormalCm": {"min": -10.0, "max": 40.0, "step": 1.0, "default": -10.0, "fmt": "%.0f"},
	"distanceStiffness": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.0},
	"distanceMaxCm": {"min": -1.0, "max": 80.0, "step": 1.0, "default": -1.0, "fmt": "%.0f"},
	"gravityZ": {"min": -1800.0, "max": 0.0, "step": 20.0, "default": -920.0, "fmt": "%.0f", "gravity": true},
	"damping": {"min": 0.0, "max": 0.35, "step": 0.005, "default": 0.035, "fmt": "%.3f"},
	"stiffness": {"min": 0.0, "max": 0.25, "step": 0.002, "default": 0.002, "fmt": "%.3f"},
	"worldDampingLocation": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.18},
	"worldDampingRotation": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.18},
	"subSteps": {"min": 1.0, "max": 8.0, "step": 1.0, "default": 3.0, "fmt": "%.0f", "integer": true},
	"particleRadius": {"min": 0.0, "max": 5.0, "step": 0.1, "default": 1.6, "fmt": "%.1f"},
	"particleFriction": {"min": 0.0, "max": 1.0, "step": 0.02, "default": 0.22},
}

const ZERO_G_PRESET := {
	"stiffness": 0.58, "lateral_stiffness": 0.25, "bend_stiffness": 0.14,
	"stretch_stiffness": 0.72, "damping": 0.04, "local_range_scale": 1.50,
	"face_clearance_mm": 1.5, "gravity_scale": 0.0, "wind_strength": 0.55,
	"iterations": 3, "substeps": 2,
}

const CHEST38 := {
	"size": 38, "pins": 40, "centers": [0, 19], "stretch_mode": 4,
	"slack": 0.04, "step_hz": 120.0, "stiffness": 1.0,
	"bone_settings": {"targetFramerate": 120, "windScale": 0.0, "stiffness": 0.06, "damping": 0.18, "angularLimit": 35.0},
	"cloth_settings": {
		"targetFramerate": 120, "subSteps": 2, "damping": 0.2, "stiffness": 0.0,
		"enableStandard": true, "standardStiffness": 0.85, "standardIterations": 3,
		"enableBend": false, "enableCollision": false,
		"referencePoseStiffness": 0.65, "referencePoseMaxCm": 0.35,
		"maxTravelCm": 0.35, "windScale": 0.0,
	},
	"volume_settings": {"volumeIterations": 3, "softBody": {"volume": {"boundary": "back", "depthM": 0.04, "strength": 0.85}}},
}

const TEN_PROXY_OVERRIDES := {
	"gravity_to_solver_scale": 100.0,
	"targetFramerate": 60,
	"resetAfterTeleport": false,
	"profile_float_fields": ["particleMass", "particleRadius", "particleFriction"],
	"use_proxy_substeps": 1,
}

const LIVE_DEFAULTS := {
	"enabled": true, "enable_standard": true, "enable_stretch": true, "enable_bend": true,
	"enable_stitch": false, "enable_local_range": true, "enable_collision": true,
	"collision_active": 1.0, "wind_scale": 1.0, "gravity_scale": 1.0, "use_curve": false,
	"use_max_nd": false, "max_nd": 0.25, "use_min_nd": false, "min_nd": -0.04,
	"normal_stiffness": 1.0, "lateral_stiffness": 1.0, "shear_stiffness": 1.0,
	"stretch_limit": 1.0, "compression_limit": 1.0, "standard_use_substep": false,
	"stretch_rigid_factor": 0.0, "stretch_use_substep": false,
	"bend_curvature": 1.0, "bend_flatness": 0.0, "bend_max_angle_deg": 180.0,
	"bend_use_substep": false, "stitch_stiffness": 0.0, "allowed_stitch_distance": 0.05,
	"stitch_use_substep": false, "local_range_max_cm": -1.0, "pin_mode": 0,
	"fixed_vertex_alpha": 10, "top_pin_band": 0.10, "particle_mass": 15.0,
	"double_sided": true, "dummy_bone_length": 0.0, "limit_angle": 180.0,
	"use_mesh_topology": true, "use_substep_collidable": true, "use_fixed_timestep": true,
	"target_framerate": 60.0, "teleport_velocity": 1500.0, "reset_after_teleport": true,
	"use_blend_translation": false, "min_translation_blend": 0.0, "max_translation_blend": 1.0,
	"simulation_method": 0, "iterations": 3, "substeps": 1, "slow_motion_factor": 1.0,
}
const LIVE_JUMP := {"gravity": 15.5, "velocity": 4.31277173, "min_velocity": 1.5, "max_velocity": 8.0}
const LIVE_MAIN_TUNING_FALLBACKS := {
	"standardStiffness": 0.9, "bendStiffness": 0.25, "stretchStiffness": 1.0,
	"allowedStretch": 0.04, "damping": 0.001, "particleFriction": 0.5,
	"particleRadius": 1.0, "worldDampingLocation": 0.0,
	"worldDampingRotation": 0.0, "stiffness": 0.0, "lateral_stiffness": 1.0,
	"local_range_scale": 1.0, "use_min_normal_dist": false, "min_normal_dist": -0.04,
	"use_max_normal_dist": false, "max_normal_dist": 0.25, "normal_stiffness": 1.0,
	"iterations": 3, "substeps": 1, "slow_motion_factor": 1.0, "wind_scale": 1.0,
}
const LIVE_STRAP_TUNING_FALLBACKS := {
	"standardStiffness": 0.85, "stretchStiffness": 0.65, "allowedStretch": 0.04,
	"bendStiffness": 0.14, "damping": 0.08, "particleFriction": 0.22,
	"particleRadius": 1.0, "worldDampingLocation": 0.0, "worldDampingRotation": 0.0,
	"stiffness": 0.016, "subSteps": 1, "lateral_stiffness": 1.0,
	"local_range_scale": 1.0, "use_min_normal_dist": false, "min_normal_dist": -0.04,
	"use_max_normal_dist": false, "max_normal_dist": 0.25, "normal_stiffness": 1.0,
	"iterations": 3,
}
const LIVE_TEN_FALLBACKS := {
	"standardStiffness": 0.96, "stretchStiffness": 0.70, "allowedStretch": 0.04,
	"bendStiffness": 0.24, "damping": 0.11, "particleFriction": 0.20,
	"particleRadius": 1.0, "worldDampingLocation": 0.0, "worldDampingRotation": 0.0,
	"stiffness": 0.0, "fixedVertexAlpha": 10, "particleMass": 15.0,
	"doubleSided": true, "useFixedTimeStep": true, "targetFramerate": 60.0,
	"teleportVelocity": 1500.0, "resetAfterTeleport": true, "simulationMethod": 0,
	"subSteps": 1,
}
