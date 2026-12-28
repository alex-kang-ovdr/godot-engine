extends RefCounted
## Authored tie simulation and bind geometry data. Runtime behavior lives in the consumers.

const BANDS := 12
const TOP := 1.395
const PITCH := 0.020
const TEN_STEP := 1.0 / 60.0
const DEFAULT_GRAVITY := Vector3.DOWN
const GRAVITY := {"magnitude_limit":2.0,"acceleration_mps2":9.81}
const CutProfile = preload("res://scripts/ezcloth_profiles/cut.gd")
const REPAIR_DELAY := CutProfile.REPAIR_DELAY
const REPAIR_TIME := CutProfile.REPAIR_TIME
const DEPTH := [0.105,0.124,0.136,0.143,0.150,0.152,0.153,0.154,0.155,0.156,0.159,0.160,0.158]
const TEN := {"standard_stiffness":1.0,"root_travel_cm":0.5,"tip_travel_cm":6.0,"bend_stiffness":0.9,"root_slack_cm":0.1,"min_normal_slack_cm":0.6,"velocity_retention":0.95,"retention_rate":120.0,"allowed_stretch":0.01,"particle_radius":0.0,"contact_iterations":8,"distance_root_band":1.0,"reference_enabled":true,"strand_slack_blend_start":2.0,"strand_slack_blend_end":5.0}
const GEOMETRY := {"root_x_offset":-0.006,"back_panel_z_min":0.15,"back_panel_y_min":1.23,"back_panel_y_max":1.25,"back_panel_y_end_min":1.44,"front_panel_z_min":0.165,"panel_center_x_max":0.03,"panel_width_x_max":0.08,"fallback_pick_radius":0.024,"half_width_min":0.005,"half_width_max":0.04,"grab_limit":0.18,"grab_depth_ratio":0.32}
const FLAGS := {
	"enableLocalRange": true,
	"independentPins": true,
	"sourceMotion": true,
}
