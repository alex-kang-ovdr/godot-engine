extends RefCounted
## Authored hair simulation and collider data. Runtime behavior lives in the consumers.

const WAIST := [
	Vector4(960,159,-131,66), Vector4(997,155,-134,78),
	Vector4(1060,139,-105,106), Vector4(1110,121,-70,114),
	Vector4(1170,92,-37,114), Vector4(1208,86,-28,116)]
const CHEST := [
	Vector4(1188,85,-28,113), Vector4(1235,94,-36,121),
	Vector4(1305,115,-65,141), Vector4(1355,132,-77,112),
	Vector4(1390,144,-74,80), Vector4(1430,112,-63,52),
	Vector4(1460,57,-52,43)]
const HIP_CENTER := Vector3(0.074, -0.012, -0.037)
const HIP_RADIUS := 0.133
const STEP := 1.0 / 60.0
const DEFAULT_GRAVITY := Vector3.DOWN
const GRAVITY := {"magnitude_limit":2.0,"acceleration_mps2":9.81}
const CONTACT_MODE_DEFAULT := "edge"
const CONTACT_ITERATIONS_BY_MODE := {"edge":1,"triangle":1,"edge1":2,"legacy":2}
const TAIL_ROOT_RANGE := [0.0, 0.012, 0.064, 0.200]

const EVE_FRONT_BANG_PREFIXES := ["EzHair_Bang_R1_", "EzHair_Bang_CR_", "EzHair_Bang_CL_", "EzHair_Bang_L1_"]
const EVE_TAIL_PREFIXES := ["Ab-TL-HairB", "EzTail_L_", "EzTail_R_", "EzTail_Outer_"]
const TACHY_HAIR_PREFIXES := ["Ab_Hair_R4_", "Ab_Hair_R3_", "Ab_Hair_R2_", "Ab_Hair_R1_", "Ab_Hair_KR", "Ab_Hair_KL", "Ab_Hair_L1_", "Ab_Hair_L2_", "Ab_Hair_L3_", "Ab_Hair_L4_"]
const TACHY_AVATAR_PREFIXES := ["Ab_Hair_KL", "Ab_Hair_KR", "Ab_Hair_L1_", "Ab_Hair_L2_", "Ab_Hair_L3_", "Ab_Hair_L4_", "Ab_Hair_R1_", "Ab_Hair_R2_", "Ab_Hair_R3_", "Ab_Hair_R4_"]

const PRESETS := {
	"Natural": {"stiffness":0.72,"lateral_stiffness":0.24,"bend_stiffness":0.14,"stretch_stiffness":0.80,"damping":0.07,"local_range_scale":1.25,"face_clearance_mm":1.5,"gravity_scale":1.0,"wind_strength":0.0,"iterations":3,"substeps":2},
	"Silky": {"stiffness":0.58,"lateral_stiffness":0.12,"bend_stiffness":0.06,"stretch_stiffness":0.72,"damping":0.024,"local_range_scale":1.85,"face_clearance_mm":1.5,"gravity_scale":1.20,"wind_strength":0.0,"iterations":3,"substeps":2},
	"Free Flow": {"stiffness":0.52,"lateral_stiffness":0.08,"bend_stiffness":0.03,"stretch_stiffness":0.68,"damping":0.015,"local_range_scale":2.50,"face_clearance_mm":1.5,"gravity_scale":1.15,"wind_strength":0.28,"iterations":3,"substeps":2},
	"Stiff": {"stiffness":0.96,"lateral_stiffness":0.78,"bend_stiffness":0.72,"stretch_stiffness":0.95,"damping":0.26,"local_range_scale":0.30,"face_clearance_mm":1.5,"gravity_scale":0.40,"wind_strength":0.0,"iterations":4,"substeps":2},
	"Wind Test": {"stiffness":0.66,"lateral_stiffness":0.18,"bend_stiffness":0.10,"stretch_stiffness":0.76,"damping":0.035,"local_range_scale":1.75,"face_clearance_mm":1.5,"gravity_scale":0.95,"wind_strength":1.80,"iterations":3,"substeps":2},
}
const DEFAULT_PARAMS := {"enabled":true,"stiffness":0.72,"lateral_stiffness":0.24,"bend_stiffness":0.14,"stretch_stiffness":0.80,"damping":0.045,"local_range_scale":1.25,"face_clearance_mm":1.5,"gravity_scale":1.05,"wind_strength":0.0,"wind_dir":Vector3(1.0,0.18,0.35),"wind_azimuth_deg":20.0,"wind_elevation_deg":10.0,"wind_gust":0.45,"wind_freq":4.2,"iterations":3,"substeps":2,"debug_sim_mesh":false}
const HAIR_TEN := {"damping_rate":60.0,"allowed_stretch":0.08,"pinch_radius":0.005,"edge_anti_pinch_stiffness":0.15,"edge_particle_friction":0.50,"edge_projection_speed_mps":0.025,"triangle_particle_friction":0.28,"other_particle_friction":0.26,"projection_speed_mps":0.08,"damping_min":0.004,"damping_max":0.7,"face_fallback_clearance_m":0.001,"wind_default_scale":1.0}
const FACE_SHAPE_OPTIONS := {"pinchEnabled":false}
const FACE_COLLIDER := {"face_center_up_bias_m":0.020,"chin_width_scale":0.29,"chin_radius_min_m":0.042,"chin_radius_max_m":0.050,"skull_width_scale":0.51,"skull_radius_min_m":0.074,"skull_radius_max_m":0.084,"chin_band_depth_scale":0.27,"chin_band_width_scale":0.18}
const BODY_COLLIDERS := {"hull_planes":64,"hull_pinch_priority":3,"torso_joint_pairs":[["Spine","Spine1"],["Spine2","Spine1"],["Neck","Head"]],"leg_joint_pairs":[["L-Thigh","L-Calf"],["L-Calf","L-Foot"],["R-Thigh","R-Calf"],["R-Calf","R-Foot"]],"leg_radii":Vector2(0.056,0.034),"neck_radii":Vector2(0.058,0.044),"hip_end_radius":0.056,"tail_pinch_priority":2}
const CARD_DATA := {"front_bang":{"tip_range":0.14,"rows":5,"width":0.022},"eve_tail":{"tip_range":0.38,"rows":10,"width":0.028},"tachy":{"tip_range":0.22,"short_rows":5,"long_rows":6,"width":0.028},"mass_fallback":Vector2(1.05,0.20),"stiffness_exponent":1.35,"face_clearance_extra_m":0.0025,"tail_tie_radius_m":0.006,"stretch_link_scale":1.08,"bang_mass":Vector2(0.22,1.05),"tail_mass_first":0.14,"tail_mass":Vector2(0.50,1.15),"tachy_row_one_range_m":0.010,"range_power_bang":1.05,"range_power_other":0.85,"default_mass":Vector2(0.65,0.55),"tail_root_width_m":0.006,"segment_length_m":Vector2(0.025,0.14),"alpha_valid_span":0.15,"alpha_sample_radius_sq":0.000784}
const WIND := {"azimuth_deg":20.0,"elevation_deg":10.0,"gust":0.45,"frequency":4.2,"frequency_floor":0.2,"base_wave":0.72,"primary_wave":0.72,"secondary_wave":0.28,"secondary_frequency":2.21,"acceleration_scale":9.2}
const MOTION := {"teleport_reset_m":0.45,"recenter_step":0.1,"initial_range_scale":1.25,"minimum_range_scale":0.05,"face_clearance_floor_m":0.001,"projection_tolerance_m":0.0001}
const LEGACY_CARD := {"enableStandard":true,"enableStretch":false,"enableBend":false,"range":0.022,"clearance":0.001,"target_framerate":60,"substeps":1,"standard_stiffness":0.55,"damping_rate":14.0,"attachment_compliance":185.0 / 3600.0,"face_center_up_bias_m":0.026,"limit_smoothstep_y":Vector2(0.075,-0.04),"audit_tolerance_m":0.000005}
const FLAGS := {
	"slidingContacts": true,
	"pinchDetection": true,
	"enableLocalRange": false,
	"sourceMotion": true,
	"independentPins": true,
}
