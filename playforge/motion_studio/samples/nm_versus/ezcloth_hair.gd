extends RefCounted

# EzCloth (btCloth::Spring architecture) uniform 2-column quad-card simMesh -> Skeleton3D bone solver.
# Every hair chain (Eve front bangs, side hair, ponytail, and Tachy hair) is built as a uniform
# 2-column rectangular quad strip (cols >= 2) with rung-width + diagonal shear links, parallel-
# transported rest frames, and 3-axis orthonormal swing+twist bone reconstruction.
# Front bangs (Zone.FRONT_BANG) and side hair (Zone.SIDE_HAIR) are strictly isolated with
# independent grain-aligned vertex alpha stiffness (COLOR_0.a) and skyward billowing lift.

enum Zone { FRONT_BANG = 0, SIDE_HAIR = 1, PONYTAIL = 2, TACHY_HAIR = 3 }

const PART_NAMES := {
	Zone.FRONT_BANG: "front_bang",
	Zone.SIDE_HAIR: "side_hair",
	Zone.PONYTAIL: "ponytail",
	Zone.TACHY_HAIR: "tachy_hair",
}
const NAME_TO_ZONE := {
	"front_bang": Zone.FRONT_BANG,
	"side_hair": Zone.SIDE_HAIR,
	"ponytail": Zone.PONYTAIL,
	"tachy_hair": Zone.TACHY_HAIR,
}
const TAIL_GAINS := [0.86, 1.04, 1.08, 1.14, 1.10, 1.24, 1.18, 0.96, 1.02, 1.20]
const DEFAULT_ALPHA_CURVES := {
	Zone.FRONT_BANG: {"fixed_end": 0.08, "free_start": 0.90, "mid_x": 0.48, "mid_y": 0.50, "free_floor": 0.12},
	Zone.SIDE_HAIR:  {"fixed_end": 0.70, "free_start": 0.96, "mid_x": 0.83, "mid_y": 0.50, "free_floor": 0.18},
	Zone.PONYTAIL:   {"fixed_end": 0.10, "free_start": 0.58, "mid_x": 0.32, "mid_y": 0.42, "free_floor": 0.05},
	Zone.TACHY_HAIR: {"fixed_end": 0.10, "free_start": 0.68, "mid_x": 0.38, "mid_y": 0.46, "free_floor": 0.08},
}
const DEFAULT_NORMAL_RANGES := {
	Zone.FRONT_BANG: {"use_min_normal_dist": false, "min_normal_dist": -0.04, "use_max_normal_dist": false, "max_normal_dist": 0.24, "normal_stiffness": 1.00},
	Zone.SIDE_HAIR:  {"use_min_normal_dist": true,  "min_normal_dist":  0.00, "use_max_normal_dist": true,  "max_normal_dist": 0.03, "normal_stiffness": 1.00},
	Zone.PONYTAIL:   {"use_min_normal_dist": false, "min_normal_dist": -0.10, "use_max_normal_dist": false, "max_normal_dist": 0.35, "normal_stiffness": 0.85},
	Zone.TACHY_HAIR: {"use_min_normal_dist": false, "min_normal_dist": -0.02, "use_max_normal_dist": false, "max_normal_dist": 0.24, "normal_stiffness": 0.90},
}
const PART_PHYS_KEYS := [
	"enabled", "stiffness", "lateral_stiffness", "bend_stiffness", "stretch_stiffness",
	"damping", "local_range_scale", "local_range_stiffness", "gravity_scale", "wind_scale",
	"use_min_normal_dist", "min_normal_dist", "use_max_normal_dist", "max_normal_dist", "normal_stiffness",
	"tail_anti_clump", "tail_anti_splay",
	"bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift", "side_wisp_scale",
]

const EVE_FRONT_BANG_PREFIXES := [
	"EzHair_Bang_R1_",
	"EzHair_Bang_CR_",
	"EzHair_Bang_CL_",
	"EzHair_Bang_L1_",
]

const EVE_SIDE_HAIR_PREFIXES := [
	"EzHair_Side_R_",
	"EzHair_Side_RF_",
	"EzHair_Side_LF_",
	"EzHair_Side_L_",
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
	"stiffness": 0.72,
	"lateral_stiffness": 0.24,
	"bend_stiffness": 0.14,
	"stretch_stiffness": 0.80,
	"damping": 0.045,
	"local_range_scale": 1.25,
	"local_range_stiffness": 0.12,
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
}

var rig: Skeleton3D
var head_bone := -1
var _head_rest := Transform3D.IDENTITY
var _head_rest_inv := Transform3D.IDENTITY
var _face_center_local := Vector3.ZERO
var _head_radius := 0.072
var _torso_a := Vector3.ZERO
var _torso_b := Vector3.ZERO
var _torso_radius := 0.105
var _chest_bone := -1
var _pelvis_bone := -1
var _l_uarm_bone := -1
var _l_farm_bone := -1
var _l_hand_bone := -1
var _r_uarm_bone := -1
var _r_farm_bone := -1
var _r_hand_bone := -1
var _live_ta := Vector3.ZERO
var _live_tb := Vector3.ZERO
var _live_arm_capsules: Array[Dictionary] = [] # {a, b, r}
var _live_arm_spheres: Array[Dictionary] = []  # {c, r}
# Flat per-tick collider buffers + tight AABB for fast-reject.
var _cap_a := PackedVector3Array()
var _cap_b := PackedVector3Array()
var _cap_ab := PackedVector3Array()
var _cap_inv_len2 := PackedFloat32Array()
var _cap_r := PackedFloat32Array()
var _cap_r2 := PackedFloat32Array()
var _cap_cnt := 0
var _sph_c := PackedVector3Array()
var _sph_r := PackedFloat32Array()
var _sph_r2 := PackedFloat32Array()
var _sph_cnt := 0
var _arm_min := Vector3.ZERO
var _arm_max := Vector3.ZERO

var part_params: Dictionary = {}
var selected_part := "all"
var show_stiff_overlay := false

# Per-zone tick caches (size 4).
var _z_stiff := PackedFloat32Array()
var _z_lat := PackedFloat32Array()
var _z_bend := PackedFloat32Array()
var _z_stretch := PackedFloat32Array()
var _z_step_keep := PackedFloat32Array()
var _z_range_scale := PackedFloat32Array()
var _z_range_stiff := PackedFloat32Array()
var _z_grav := PackedFloat32Array()
var _z_wind := PackedFloat32Array()
var _z_enabled := PackedFloat32Array()
var _z_use_min_nd := PackedFloat32Array()
var _z_min_nd := PackedFloat32Array()
var _z_use_max_nd := PackedFloat32Array()
var _z_max_nd := PackedFloat32Array()
var _z_nd_stiff := PackedFloat32Array()
var _z_bang_alpha := 0.78
var _z_bang_bend := 0.58
var _z_bang_rad := 0.558
var _z_bang_lift := 1.15
var _z_side_scale := 0.45
var _z_clump := 1.0
var _z_splay := 1.0

var _tail_tie_bone := -1
var _tail_tie_rest := Transform3D.IDENTITY
var _tail_strand_ids: Array[int] = []
var _bang_strand_ids: Array[int] = []
var _tachy_strand_ids: Array[int] = []
var _chain_groups: Array[Dictionary] = []     # {strands: Array[int], is_tail: bool, count, ...}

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
var _vtx_alpha_sampled := false

# Flat link & bone-mapping buffers compiled once at setup.
var _sl_a := PackedInt32Array()
var _sl_b := PackedInt32Array()
var _sl_kind := PackedInt32Array()
var _sl_len := PackedFloat32Array()
var _sl_cnt := 0
var _bl_a := PackedInt32Array()
var _bl_b := PackedInt32Array()
var _bl_len := PackedFloat32Array()
var _bl_cnt := 0
var _tl_anchor := PackedInt32Array()
var _tl_idx := PackedInt32Array()
var _tl_max_len := PackedFloat32Array()
var _tl_cnt := 0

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

var previous := Transform3D.IDENTITY
var last_speed := Vector3.ZERO
var _last_grav_local := Vector3.DOWN * 9.81
var _clock := 0.0
var fresh := true
var _min_gap_seen := INF
var _peak_seen := 0.0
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
	for arr in [_z_stiff, _z_lat, _z_bend, _z_stretch, _z_step_keep, _z_range_scale, _z_range_stiff, _z_grav, _z_wind, _z_enabled, _z_use_min_nd, _z_min_nd, _z_use_max_nd, _z_max_nd, _z_nd_stiff]:
		arr.resize(4)
	init_part_params()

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
	return {
		"enabled": bool(params.get("enabled", true)),
		"stiffness": float(params.get("stiffness", 0.72)),
		"lateral_stiffness": float(params.get("lateral_stiffness", 0.24)),
		"bend_stiffness": float(params.get("bend_stiffness", 0.14)),
		"stretch_stiffness": float(params.get("stretch_stiffness", 0.80)),
		"damping": float(params.get("damping", 0.045)),
		"local_range_scale": float(params.get("local_range_scale", 1.25)),
		"local_range_stiffness": float(params.get("local_range_stiffness", 0.12)),
		"use_min_normal_dist": bool(DEFAULT_NORMAL_RANGES[z].use_min_normal_dist),
		"min_normal_dist": float(DEFAULT_NORMAL_RANGES[z].min_normal_dist),
		"use_max_normal_dist": bool(DEFAULT_NORMAL_RANGES[z].use_max_normal_dist),
		"max_normal_dist": float(DEFAULT_NORMAL_RANGES[z].max_normal_dist),
		"normal_stiffness": float(DEFAULT_NORMAL_RANGES[z].normal_stiffness),
		"gravity_scale": float(params.get("gravity_scale", 1.05)),
		"wind_scale": 1.0,
		"tail_anti_clump": 1.0,
		"tail_anti_splay": 1.0,
		"bang_alpha_stiff": float(params.get("bang_alpha_stiff", 0.78)),
		"bang_bend_stiffness": float(params.get("bang_bend_stiffness", 0.58)),
		"bang_max_bend_deg": float(params.get("bang_max_bend_deg", 32.0)),
		"bang_lift": float(params.get("bang_lift", 1.15)),
		"side_wisp_scale": float(params.get("side_wisp_scale", 0.45)),
		"alpha_curve": (DEFAULT_ALPHA_CURVES[z] as Dictionary).duplicate(true),
	}

func init_part_params() -> void:
	part_params.clear()
	for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR]:
		part_params[z] = _make_part_dict(z)

func _sync_all_parts_from_global(reset_curves := false) -> void:
	for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR]:
		if not part_params.has(z):
			part_params[z] = _make_part_dict(z)
			continue
		var pp: Dictionary = part_params[z]
		for k in ["enabled", "stiffness", "lateral_stiffness", "bend_stiffness", "stretch_stiffness", "damping", "local_range_scale", "local_range_stiffness", "gravity_scale", "bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift", "side_wisp_scale"]:
			if params.has(k):
				pp[k] = params[k]
		if reset_curves:
			pp["alpha_curve"] = (DEFAULT_ALPHA_CURVES[z] as Dictionary).duplicate(true)
			pp["wind_scale"] = 1.0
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
		for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR]:
			for st in strands:
				if int(st.zone) == z:
					active.append(z)
					break
		return active
	if NAME_TO_ZONE.has(part_name):
		return [int(NAME_TO_ZONE[part_name])]
	return []

func set_global_param(key: String, val: Variant) -> void:
	params[key] = val
	if key in PART_PHYS_KEYS:
		for z in part_params:
			(part_params[z] as Dictionary)[key] = val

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
			if k in PART_PHYS_KEYS:
				pp[k] = p[k]

func set_part_param(part_name: String, key: String, val: Variant) -> void:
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

func reset_part(part_name: String) -> void:
	if part_name == "all" or part_name == "":
		for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR]:
			part_params[z] = _make_part_dict(z)
			recompute_zone_alpha_weights(z)
		return
	for z in _target_zones_for_part(part_name):
		part_params[z] = _make_part_dict(z)
		recompute_zone_alpha_weights(z)

func recompute_zone_alpha_weights(zone: int) -> void:
	if not part_params.has(zone):
		return
	var curve: Dictionary = part_params[zone].alpha_curve
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	for i in p_pos.size():
		if p_zone[i] != zone:
			continue
		var r := p_row[i]
		var t_eval: float = clampf(1.0 - p_base_vtx_stiff[i], 0.0, 1.0) if (zone == Zone.FRONT_BANG and _vtx_alpha_sampled) else p_t[i]
		var s: float = 1.0 if r == 0 else eval_alpha_curve(t_eval, curve)
		p_vtx_stiff[i] = s
		var locked: bool = (r == 0) or (t_eval <= fe + 0.002)
		if locked:
			p_inv_mass[i] = 0.0
			p_pos[i] = p_rest[i]
			p_prev[i] = p_rest[i]
			p_alpha_restore[i] = 0.0
			p_alpha_wind[i] = 0.0
			if zone == Zone.SIDE_HAIR:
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
				p_alpha_restore[i] = lerpf(0.0, 140.0, s * s)
				p_alpha_wind[i] = lerpf(0.15, 1.0, free_f)
			else:
				p_inv_mass[i] = lerpf(0.18, 1.20, free_f)
				p_alpha_restore[i] = lerpf(0.0, 110.0, s * s)
				p_alpha_wind[i] = lerpf(0.18, 1.0, free_f)

func get_parts_telemetry() -> Dictionary:
	var out: Dictionary = {}
	for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL, Zone.TACHY_HAIR]:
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
		out[pname] = copy
	return out

func _clear_data() -> void:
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
	_sl_a.clear(); _sl_b.clear(); _sl_kind.clear(); _sl_len.clear(); _sl_cnt = 0
	_bl_a.clear(); _bl_b.clear(); _bl_len.clear(); _bl_cnt = 0
	_tl_anchor.clear(); _tl_idx.clear(); _tl_max_len.clear(); _tl_cnt = 0
	_bone_idx.clear(); _bone_l0a.clear(); _bone_l0b.clear(); _bone_r0a.clear(); _bone_r0b.clear()
	_bone_l1a.clear(); _bone_l1b.clear(); _bone_r1a.clear(); _bone_r1b.clear()
	_bone_f0.clear(); _bone_f1.clear(); _bone_rf.clear(); _bone_rloc_b.clear(); _bone_roff.clear(); _bone_cnt = 0
	_cached_quad_stats = {}
	_vtx_alpha_sampled = false
	_live_arm_capsules.clear()
	_live_arm_spheres.clear()
	_cap_cnt = 0; _sph_cnt = 0
	_tail_tie_bone = -1
	_tail_tie_rest = Transform3D.IDENTITY
	_tail_strand_ids.clear()
	_bang_strand_ids.clear()
	_tachy_strand_ids.clear()
	_chain_groups.clear()
	standard_links.clear()
	stretch_links.clear()
	bend_links.clear()
	sim_quads.clear()
	strands.clear()
	_total_bones = 0
	_min_gap_seen = INF
	_peak_seen = 0.0
	init_part_params()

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
	_head_radius = clampf((hi.x - lo.x) * 0.44, 0.062, 0.082)
	_torso_a = _head_rest_inv * (_head_rest.origin + Vector3(0.0, -0.14, -0.01))
	_torso_b = _head_rest_inv * (_head_rest.origin + Vector3(0.0, -0.58, -0.02))
	_torso_radius = 0.105
	return skin

func _support_along(skin: PackedVector3Array, n: Vector3) -> float:
	var plane := -INF
	for pt in skin:
		plane = maxf(plane, pt.dot(n))
	return plane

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
	var sup := _support_along(skin, n)
	var base_clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)
	var t := float(row) / float(maxi(rows - 1, 1))
	var max_d := 0.0 if row == 0 else max_tip_range * pow(t, 1.05 if zone == Zone.FRONT_BANG else 0.85)
	if row > 0:
		p += n * maxf(0.0, sup + base_clearance - p.dot(n))
	var im := 0.0 if row == 0 else (0.65 + 0.55 * t)
	if zone == Zone.SIDE_HAIR:
		im = 0.0 if row <= rows - 2 else 0.55
		max_d = 0.0 if row <= rows - 2 else max_tip_range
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
	p_t.append(t)
	p_alpha_restore.append(0.0)
	p_alpha_wind.append(1.0)
	p_tail_slot.append(-1)
	return idx

func _add_2col_card_strand(prefix: String, sheet: int, bone_indices: Array[int], skin: PackedVector3Array, max_tip_range: float, zone: int, rows: int, card_width: float) -> int:
	if bone_indices.is_empty():
		return -1
	var rest_locals: Array[Transform3D] = []
	var bone_pts: Array[Vector3] = []
	for bi in bone_indices:
		var rl := _head_rest_inv * rig.get_bone_global_rest(bi)
		rest_locals.append(rl)
		bone_pts.append(rl.origin)
	if bone_pts.size() >= 2:
		var tip_dir := (bone_pts[-1] - bone_pts[-2]).normalized()
		var seg_len := clampf(bone_pts[-2].distance_to(bone_pts[-1]), 0.025, 0.14)
		bone_pts.append(bone_pts[-1] + tip_dir * seg_len)
	else:
		bone_pts.append(bone_pts[-1] + Vector3.DOWN * 0.04)

	# Arc-length parameterization of original bone polyline.
	var cum_s: Array[float] = [0.0]
	for k in range(1, bone_pts.size()):
		cum_s.append(cum_s[k - 1] + bone_pts[k - 1].distance_to(bone_pts[k]))
	var total_len := maxf(1e-4, cum_s[-1])
	var bone_u: Array[float] = []
	for s in cum_s:
		bone_u.append(s / total_len)

	# Face-cleared & chord-equalized centerline resampling (keeps every quad height uniform).
	var base_clr := maxf(0.001, float(params.face_clearance_mm) * 0.001) + 0.0025
	var guide_pts: Array[Vector3] = []
	for k in bone_pts.size():
		var gp: Vector3 = bone_pts[k]
		if k > 0:
			var gn := (gp - _face_center_local).normalized()
			if not gn.is_zero_approx():
				var gsup := _support_along(skin, gn)
				gp += gn * maxf(0.0, gsup + base_clr - gp.dot(gn))
		guide_pts.append(gp)

	var g_cum: Array[float] = [0.0]
	for k in range(1, guide_pts.size()):
		g_cum.append(g_cum[k - 1] + guide_pts[k - 1].distance_to(guide_pts[k]))
	var g_len := maxf(1e-4, g_cum[-1])
	var row_cnt := maxi(2, rows)
	var centers: Array[Vector3] = []
	for r in row_cnt:
		centers.append(_sample_polyline(guide_pts, g_cum, (float(r) / float(row_cnt - 1)) * g_len))

	for _eq in 4:
		for r in range(1, row_cnt):
			var cn := (centers[r] - _face_center_local).normalized()
			if not cn.is_zero_approx():
				var csup := _support_along(skin, cn)
				centers[r] += cn * maxf(0.0, csup + base_clr - centers[r].dot(cn))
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
	_chest_bone = rig.find_bone("Bip001-Spine2")
	if _chest_bone < 0:
		_chest_bone = rig.find_bone("Bip001-Spine1")
	_pelvis_bone = rig.find_bone("Bip001-Pelvis")
	_l_uarm_bone = rig.find_bone("Bip001-L-UpperArm")
	_l_farm_bone = rig.find_bone("Bip001-L-Forearm")
	_l_hand_bone = rig.find_bone("Bip001-L-Hand")
	_r_uarm_bone = rig.find_bone("Bip001-R-UpperArm")
	_r_farm_bone = rig.find_bone("Bip001-R-Forearm")
	_r_hand_bone = rig.find_bone("Bip001-R-Hand")

static func _push_sphere(pt: Vector3, c: Vector3, radius: float) -> Vector3:
	var d := pt - c
	var l := d.length()
	if l < radius and l > 0.0001:
		return c + (d / l) * radius
	return pt

func _push_capsule(pt: Vector3, a: Vector3, b: Vector3, radius: float) -> Vector3:
	var cp := _closest_on_seg(pt, a, b)
	return _push_sphere(pt, cp, radius)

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

func setup_eve(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D, bangs_mesh: MeshInstance3D = null) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	_cache_body_bones()
	source_label = "eve"
	var skin := _compute_face_planes(face)

	# Sheet 0: 4 Front Bang 2-column uniform quad cards (5 rows x 2 cols each = 40p, 16q, 12b).
	var front_bang_strands: Array[int] = []
	for prefix in EVE_FRONT_BANG_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			front_bang_strands.append(_add_2col_card_strand(prefix, 0, bones, skin, 0.18, Zone.FRONT_BANG, 5, 0.022))
	_bang_strand_ids = front_bang_strands.duplicate()
	if front_bang_strands.size() >= 2:
		_register_anti_clump_group(front_bang_strands, 1, 0.68, 0.014, 0.026)

	# Sheet 1: 4 Side Hair 2-column uniform quad cards (4 rows x 2 cols each = 32p, 12q, 12b).
	# Strictly isolated: zero links between Front Bangs and Side Hair.
	var side_strands: Array[int] = []
	for sprefix in EVE_SIDE_HAIR_PREFIXES:
		var sbones := _find_chain_bones(sprefix)
		if sbones.size() >= 2:
			side_strands.append(_add_2col_card_strand(sprefix, 1, sbones, skin, 0.014, Zone.SIDE_HAIR, 4, 0.022))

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

	# Sheet 2: 10 independent Ponytail 2-column uniform quad cards (8 rows x 2 cols each = 160p, 70q, 71b).
	var tail_strands: Array[int] = []
	for tprefix in EVE_TAIL_PREFIXES:
		var tbones := _find_chain_bones(tprefix)
		if tprefix == "Ab-TL-HairB" and _tail_tie_bone >= 0:
			tbones.erase(_tail_tie_bone)
		if tbones.size() >= 2:
			tail_strands.append(_add_2col_card_strand(tprefix, 2, tbones, skin, 0.26, Zone.PONYTAIL, 8, 0.018))
	_tail_strand_ids = tail_strands.duplicate()
	if tail_strands.size() >= 2:
		_register_anti_clump_group(tail_strands, 2, 0.80, 0.016, 0.032, 0.04, 0.20, true)

	for z in [Zone.FRONT_BANG, Zone.SIDE_HAIR, Zone.PONYTAIL]:
		recompute_zone_alpha_weights(z)
	_compile_flat_buffers()
	var qs := quad_quality_stats()
	var bva_str := "%.2f->%.2f" % [root_sum / maxf(1.0, float(fb_cnt)), tip_sum / maxf(1.0, float(fb_cnt))]
	print("EZCLOTH eve particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " strands=", strands.size(), " tail_chains=", tail_strands.size(), " quads=", qs.quad_count, " min_cols=", qs.min_cols, " dy_err=", snappedf(float(qs.max_dy_err), 0.001), " corner_deg=", snappedf(float(qs.avg_corner_deg), 0.1), " inter_links=", inter_chain_link_count(), " bang_vtx_alpha=", bva_str, " sampled=", _vtx_alpha_sampled)

func setup_tachy(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	_cache_body_bones()
	source_label = "tachy"
	var skin := _compute_face_planes(face)

	var tach_strands: Array[int] = []
	for prefix in TACHY_HAIR_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			tach_strands.append(_add_2col_card_strand(prefix, 0, bones, skin, 0.22, Zone.TACHY_HAIR, 5, 0.028))
	_tachy_strand_ids = tach_strands.duplicate()
	if tach_strands.size() >= 2:
		_register_anti_clump_group(tach_strands, 1, 0.68, 0.018, 0.036, 0.0, 0.0, false)
	recompute_zone_alpha_weights(Zone.TACHY_HAIR)
	_compile_flat_buffers()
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
	for i in p_pos.size():
		p_tail_slot[i] = _tail_strand_ids.find(p_strand_id[i]) if p_zone[i] == Zone.PONYTAIL else -1

	_bone_idx.clear(); _bone_l0a.clear(); _bone_l0b.clear(); _bone_r0a.clear(); _bone_r0b.clear()
	_bone_l1a.clear(); _bone_l1b.clear(); _bone_r1a.clear(); _bone_r1b.clear()
	_bone_f0.clear(); _bone_f1.clear(); _bone_rf.clear(); _bone_rloc_b.clear(); _bone_roff.clear()
	for st in strands:
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		var n := l_ids.size()
		if n < 2:
			continue
		var bones: Array = st.bones
		var bone_u: Array = st.bone_u
		var rloc: Array = st.rest_locals
		var rframes: Array = st.rest_frames
		var roffs: Array = st.bone_rest_offsets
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
	_bone_cnt = _bone_idx.size()
	_cached_quad_stats = _compute_quad_quality_stats()

func _register_anti_clump_group(s_ids: Array[int], start_row: int, ratio: float, min_d: float, max_d: float, max_rel_base := 0.0, max_rel_tip := 0.0, is_tail := false) -> void:
	var la_arr := PackedInt32Array()
	var ra_arr := PackedInt32Array()
	var lb_arr := PackedInt32Array()
	var rb_arr := PackedInt32Array()
	var sep_arr := PackedFloat32Array()
	var sep_sq_arr := PackedFloat32Array()
	var max_rel_arr := PackedFloat32Array()
	var max_rel_sq_arr := PackedFloat32Array()
	var dir_arr := PackedVector3Array()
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
				var ca := 0.5 * (p_rest[la_i] + p_rest[ra_i])
				var cb := 0.5 * (p_rest[lb_i] + p_rest[rb_i])
				var diff := cb - ca
				var rest_d := diff.length()
				var sep := clampf(rest_d * ratio, min_d, max_d)
				var frac := float(r) / float(maxi(rows - 1, 1))
				var max_rel := lerpf(max_rel_base, max_rel_tip, frac) if max_rel_tip > 0.0 else 0.0
				var dir := (diff / rest_d) if rest_d > 0.0005 else Vector3(1.0 if (j % 2 == 0) else -1.0, 0.0, 0.15).normalized()
				la_arr.append(la_i)
				ra_arr.append(ra_i)
				lb_arr.append(lb_i)
				rb_arr.append(rb_i)
				sep_arr.append(sep)
				sep_sq_arr.append(sep * sep)
				max_rel_arr.append(max_rel)
				max_rel_sq_arr.append(max_rel * max_rel)
				dir_arr.append(dir)
	if not la_arr.is_empty():
		_chain_groups.append({
			"strands": s_ids.duplicate(),
			"is_tail": is_tail,
			"count": la_arr.size(),
			"has_antisplay": max_rel_tip > 0.0,
			"la": la_arr,
			"ra": ra_arr,
			"lb": lb_arr,
			"rb": rb_arr,
			"sep": sep_arr,
			"sep_sq": sep_sq_arr,
			"max_rel": max_rel_arr,
			"max_rel_sq": max_rel_sq_arr,
			"dir": dir_arr,
		})

func _separate_chain_groups(include_antisplay := true, reps := 2) -> void:
	for grp in _chain_groups:
		var is_tail: bool = bool(grp.get("is_tail", false))
		var splay_scale := _z_splay if is_tail else 1.0
		var clump_scale := _z_clump if is_tail else 1.0
		var cnt: int = int(grp.count)
		var la_arr: PackedInt32Array = grp.la
		var ra_arr: PackedInt32Array = grp.ra
		var lb_arr: PackedInt32Array = grp.lb
		var rb_arr: PackedInt32Array = grp.rb
		var sep_arr: PackedFloat32Array = grp.sep
		var sep_sq_arr: PackedFloat32Array = grp.sep_sq
		var dir_arr: PackedVector3Array = grp.dir
		# Pass A: relative-displacement anti-splay (decoupled from differing chain rest lengths).
		if include_antisplay and bool(grp.has_antisplay) and splay_scale > 0.01:
			var max_rel_arr: PackedFloat32Array = grp.max_rel
			var max_rel_sq_arr: PackedFloat32Array = grp.max_rel_sq
			var sp_gain := clampf(0.42 * splay_scale, 0.0, 0.85)
			for k in cnt:
				var mr_sq: float = max_rel_sq_arr[k]
				if mr_sq <= 0.0:
					continue
				var la: int = la_arr[k]
				var ra: int = ra_arr[k]
				var lb: int = lb_arr[k]
				var rb: int = rb_arr[k]
				var rel := 0.5 * ((p_pos[lb] - p_rest[lb]) + (p_pos[rb] - p_rest[rb]) - (p_pos[la] - p_rest[la]) - (p_pos[ra] - p_rest[ra]))
				var rlen_sq := rel.length_squared()
				if rlen_sq > mr_sq and rlen_sq > 0.00000025:
					var rlen := sqrt(rlen_sq)
					var pull := (rel / rlen) * ((rlen - max_rel_arr[k]) * sp_gain)
					if p_inv_mass[la] > 0.0: p_pos[la] += pull
					if p_inv_mass[ra] > 0.0: p_pos[ra] += pull
					if p_inv_mass[lb] > 0.0: p_pos[lb] -= pull
					if p_inv_mass[rb] > 0.0: p_pos[rb] -= pull
		# Pass B: iterative minimum-distance anti-clump repulsion with length_squared fast-reject.
		if clump_scale > 0.01:
			var cl_sq_mul := clump_scale * clump_scale
			for _rep in reps:
				for k in cnt:
					var la: int = la_arr[k]
					var ra: int = ra_arr[k]
					var lb: int = lb_arr[k]
					var rb: int = rb_arr[k]
					var diff := 0.5 * ((p_pos[lb] + p_pos[rb]) - (p_pos[la] + p_pos[ra]))
					var dist_sq := diff.length_squared()
					if dist_sq < sep_sq_arr[k] * cl_sq_mul:
						var dist := sqrt(dist_sq)
						var dir: Vector3 = (diff / dist) if dist > 0.0005 else dir_arr[k]
						var push := dir * ((sep_arr[k] * clump_scale - dist) * 0.50)
						if p_inv_mass[la] > 0.0: p_pos[la] -= push
						if p_inv_mass[ra] > 0.0: p_pos[ra] -= push
						if p_inv_mass[lb] > 0.0: p_pos[lb] += push
						if p_inv_mass[rb] > 0.0: p_pos[rb] += push

func _project_colliders_and_range(clearance: float, grouped_only := false) -> void:
	for i in p_pos.size():
		if p_inv_mass[i] <= 0.0:
			continue
		var z_i: int = p_zone[i]
		if grouped_only and z_i == Zone.SIDE_HAIR:
			continue
		if _z_enabled[z_i] <= 0.5:
			continue
		var cur := p_pos[i]
		var n := p_norm[i]
		var sup := p_support[i]
		var lim := p_max_dist[i] * _z_range_scale[z_i]
		if z_i == Zone.FRONT_BANG:
			lim = minf(lim, 0.26)
		elif z_i == Zone.SIDE_HAIR:
			lim = minf(lim, p_max_dist[i] * _z_side_scale) if p_max_dist[i] > 0.0145 else minf(lim, 0.014 * _z_side_scale)
		elif z_i == Zone.PONYTAIL:
			lim = minf(lim, 0.46)

		var row_i := p_row[i]
		var use_head_sphere: bool = (z_i == Zone.PONYTAIL) or (z_i == Zone.FRONT_BANG) or (z_i == Zone.TACHY_HAIR and row_i >= 2)
		var is_long: bool = (z_i == Zone.PONYTAIL) or (z_i == Zone.TACHY_HAIR and row_i >= 2)
		if use_head_sphere:
			var r_head := minf(_head_radius, p_rest[i].distance_to(_face_center_local) - 0.002)
			if r_head > 0.02:
				cur = _push_sphere(cur, _face_center_local, r_head)
		var arm_near := false
		if is_long and row_i >= 2:
			cur = _push_capsule(cur, _live_ta, _live_tb, 0.130)
			if _cap_cnt > 0 or _sph_cnt > 0:
				arm_near = (cur.x >= _arm_min.x and cur.x <= _arm_max.x and cur.y >= _arm_min.y and cur.y <= _arm_max.y and cur.z >= _arm_min.z and cur.z <= _arm_max.z)
				if arm_near:
					for si in _sph_cnt:
						var ds := cur - _sph_c[si]
						var dl2 := ds.length_squared()
						if dl2 < _sph_r2[si] and dl2 > 1e-8:
							cur = _sph_c[si] + ds * (_sph_r[si] / sqrt(dl2))
					for ci in _cap_cnt:
						var t_c := clampf((cur - _cap_a[ci]).dot(_cap_ab[ci]) * _cap_inv_len2[ci], 0.0, 1.0)
						var cp := _cap_a[ci] + _cap_ab[ci] * t_c
						var dc := cur - cp
						var d2 := dc.length_squared()
						if d2 < _cap_r2[ci] and d2 > 1e-8:
							cur = cp + dc * (_cap_r[ci] / sqrt(d2))

		# Hard outward supporting-plane clearance & Local Range clamp.
		var min_plane := sup + clearance
		var proj := cur.dot(n)
		if proj < min_plane:
			cur += n * (min_plane - proj)
		var offset := cur - p_rest[i]
		if _z_use_min_nd[z_i] > 0.5 or _z_use_max_nd[z_i] > 0.5:
			var proj_n := offset.dot(n)
			var nk := _z_nd_stiff[z_i]
			if _z_use_min_nd[z_i] > 0.5 and proj_n < _z_min_nd[z_i]:
				offset += n * ((_z_min_nd[z_i] - proj_n) * nk)
			elif _z_use_max_nd[z_i] > 0.5 and proj_n > _z_max_nd[z_i]:
				offset -= n * ((proj_n - _z_max_nd[z_i]) * nk)
		elif z_i == Zone.TACHY_HAIR and row_i < 2:
			var nd := offset.dot(n)
			if nd < 0.0:
				offset -= n * nd
		offset = offset.limit_length(lim)
		cur = p_rest[i] + offset
		proj = cur.dot(n)
		if proj < min_plane:
			cur += n * (min_plane - proj)

		# Constrained tangent-slide projection for ponytail vs animated arm capsules (AABB fast-reject).
		if z_i == Zone.PONYTAIL and arm_near and _cap_cnt > 0:
			for _ai in 6:
				var pushed := false
				for ci in _cap_cnt:
					var t_c := clampf((cur - _cap_a[ci]).dot(_cap_ab[ci]) * _cap_inv_len2[ci], 0.0, 1.0)
					var cp := _cap_a[ci] + _cap_ab[ci] * t_c
					var d_cap := cur - cp
					var dl2 := d_cap.length_squared()
					if dl2 < _cap_r2[ci]:
						pushed = true
						var dl_cap := sqrt(dl2)
						var cr := _cap_r[ci]
						var u := (d_cap / dl_cap) if dl_cap > 0.0001 else (cur - p_rest[i]).normalized()
						if u.is_zero_approx():
							u = Vector3.UP
						var out_pt := cp + u * (cr + 0.0005)
						var off_out := out_pt - p_rest[i]
						if off_out.length_squared() > lim * lim:
							var to_rest := p_rest[i] - out_pt
							var tang := to_rest - u * to_rest.dot(u)
							if tang.length_squared() < 0.000001:
								tang = u.cross(Vector3.UP if absf(u.y) < 0.9 else Vector3.RIGHT)
							if not tang.is_zero_approx():
								var slide := minf(tang.length(), (off_out.length() - lim) * 1.5 + 0.008)
								out_pt += tang.normalized() * slide
								var t2 := clampf((out_pt - _cap_a[ci]).dot(_cap_ab[ci]) * _cap_inv_len2[ci], 0.0, 1.0)
								var cp2 := _cap_a[ci] + _cap_ab[ci] * t2
								var d2 := out_pt - cp2
								var l2 := d2.length_squared()
								if l2 > 1e-8:
									out_pt = cp2 + d2 * ((cr + 0.0005) / sqrt(l2))
						cur = out_pt
				if not pushed:
					break
				var off2 := cur - p_rest[i]
				if off2.length_squared() > lim * lim:
					cur = p_rest[i] + off2.limit_length(lim)
				proj = cur.dot(n)
				if proj < min_plane:
					cur += n * (min_plane - proj)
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
	_min_gap_seen = INF
	_peak_seen = 0.0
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

func tick(head_world: Transform3D, dt: float) -> void:
	if not rig or head_bone < 0 or p_pos.is_empty():
		return
	if dt <= 0.0:
		return
	var _t0 := Time.get_ticks_usec()
	_clock += dt
	var grav_local := head_world.basis.inverse() * (Vector3.DOWN * 9.81)
	var head_up_l := (head_world.basis.inverse() * Vector3.UP).normalized()

	if not bool(params.enabled):
		for i in p_pos.size():
			p_pos[i] = p_rest[i]
			p_prev[i] = p_rest[i]
		last_wind_vec = Vector3.ZERO
		_apply_to_skeleton()
		_draw_debug(head_world)
		last_solve_us = Time.get_ticks_usec() - _t0
		return

	if fresh or head_world.origin.distance_to(previous.origin) > 0.45:
		previous = head_world
		last_speed = Vector3.ZERO
		_last_grav_local = grav_local
		fresh = false
		for i in p_pos.size():
			p_pos[i] = p_rest[i]
			p_prev[i] = p_rest[i]

	var count := p_pos.size()
	var inv_rot: Basis = head_world.basis.inverse() * previous.basis
	var q_rot: Quaternion = inv_rot.get_rotation_quaternion().normalized()
	if q_rot.get_angle() < 0.85:
		for i in count:
			if p_inv_mass[i] <= 0.0:
				continue
			var zi: int = p_zone[i]
			if zi == Zone.SIDE_HAIR:
				continue
			var rw := clampf(float(p_row[i]) / 3.0, 0.25, 1.0)
			var gain := 0.55 if zi == Zone.FRONT_BANG else (0.42 if zi == Zone.PONYTAIL else 0.80)
			var ql := Quaternion.IDENTITY.slerp(q_rot, gain * rw)
			p_pos[i] = ql * p_pos[i]
			p_prev[i] = ql * p_prev[i]

	# Live animated torso capsule + L/R UpperArm & Forearm capsules + Shoulder/Hand spheres in Head-local space.
	var head_inv := rig.get_bone_global_pose(head_bone).affine_inverse()
	_live_ta = _torso_a
	_live_tb = _torso_b
	if _chest_bone >= 0 and _pelvis_bone >= 0:
		_live_ta = head_inv * rig.get_bone_global_pose(_chest_bone).origin + Vector3(0.0, 0.05, 0.01)
		_live_tb = head_inv * rig.get_bone_global_pose(_pelvis_bone).origin
	_live_arm_capsules.clear()
	_live_arm_spheres.clear()
	_cap_a.clear(); _cap_b.clear(); _cap_ab.clear(); _cap_inv_len2.clear(); _cap_r.clear(); _cap_r2.clear()
	_sph_c.clear(); _sph_r.clear(); _sph_r2.clear()
	_arm_min = Vector3(INF, INF, INF)
	_arm_max = Vector3(-INF, -INF, -INF)
	var _add_arm_sph := func(c: Vector3, r: float) -> void:
		_live_arm_spheres.append({"c": c, "r": r})
		_sph_c.append(c); _sph_r.append(r); _sph_r2.append(r * r)
		_arm_min = _arm_min.min(c - Vector3.ONE * (r + 0.02))
		_arm_max = _arm_max.max(c + Vector3.ONE * (r + 0.02))
	var _add_arm_cap := func(a: Vector3, b: Vector3, r: float) -> void:
		_live_arm_capsules.append({"a": a, "b": b, "r": r})
		var ab := b - a
		_cap_a.append(a); _cap_b.append(b); _cap_ab.append(ab)
		_cap_inv_len2.append(1.0 / maxf(1e-8, ab.length_squared()))
		_cap_r.append(r); _cap_r2.append(r * r)
		_arm_min = _arm_min.min(a.min(b) - Vector3.ONE * (r + 0.02))
		_arm_max = _arm_max.max(a.max(b) + Vector3.ONE * (r + 0.02))
	if _l_uarm_bone >= 0:
		var lu := head_inv * rig.get_bone_global_pose(_l_uarm_bone).origin
		_add_arm_sph.call(lu, 0.088)
		if _l_farm_bone >= 0:
			var lf := head_inv * rig.get_bone_global_pose(_l_farm_bone).origin
			_add_arm_cap.call(lu, lf, 0.068)
			if _l_hand_bone >= 0:
				var lh := head_inv * rig.get_bone_global_pose(_l_hand_bone).origin
				_add_arm_cap.call(lf, lh, 0.056)
				_add_arm_sph.call(lh, 0.052)
	if _r_uarm_bone >= 0:
		var ru := head_inv * rig.get_bone_global_pose(_r_uarm_bone).origin
		_add_arm_sph.call(ru, 0.088)
		if _r_farm_bone >= 0:
			var rf := head_inv * rig.get_bone_global_pose(_r_farm_bone).origin
			_add_arm_cap.call(ru, rf, 0.068)
			if _r_hand_bone >= 0:
				var rh := head_inv * rig.get_bone_global_pose(_r_hand_bone).origin
				_add_arm_cap.call(rf, rh, 0.056)
				_add_arm_sph.call(rh, 0.052)
	_cap_cnt = _cap_a.size()
	_sph_cnt = _sph_c.size()

	var speed := (head_world.origin - previous.origin) / dt
	var accel_local := head_world.basis.inverse() * ((last_speed - speed) / dt).limit_length(42.0)
	var rel_air_l := head_world.basis.inverse() * (-speed).limit_length(12.0)
	var fall_speed := maxf(0.0, -speed.y - 0.35)
	var grav_delta := (grav_local - _last_grav_local) * float(params.gravity_scale)
	last_speed = speed
	previous = head_world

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
	var w_str := float(params.wind_strength)
	var gust_amp: float = float(params.get("wind_gust", 0.45))
	var wfreq: float = maxf(0.2, float(params.get("wind_freq", 4.2)))
	var wave: float = maxf(0.0, 0.72 + gust_amp * (0.72 * sin(_clock * wfreq) + 0.28 * cos(_clock * wfreq * 2.21)))
	last_wind_vec = wdir * w_str * wave * 9.2

	var substeps := clampi(int(params.substeps), 1, 4)
	var iters := clampi(int(params.iterations), 1, 6)
	var sub_dt := dt / float(substeps)
	var sub_dt2 := sub_dt * sub_dt
	var clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)

	# Unpack per-zone parameters once per tick into flat PackedFloat32Arrays.
	for z in 4:
		var pp: Dictionary = part_params.get(z, params)
		_z_enabled[z] = 1.0 if bool(pp.get("enabled", true)) else 0.0
		_z_stiff[z] = clampf(float(pp.get("stiffness", params.stiffness)), 0.05, 1.0)
		_z_lat[z] = clampf(float(pp.get("lateral_stiffness", params.lateral_stiffness)), 0.0, 1.0)
		_z_bend[z] = clampf(float(pp.get("bend_stiffness", params.bend_stiffness)), 0.0, 1.0)
		_z_stretch[z] = clampf(float(pp.get("stretch_stiffness", params.stretch_stiffness)), 0.0, 1.0)
		var damp_z := clampf(float(pp.get("damping", params.damping)), 0.004, 0.70)
		_z_step_keep[z] = pow(1.0 - damp_z, 1.0 / float(substeps))
		_z_range_scale[z] = maxf(0.05, float(pp.get("local_range_scale", params.local_range_scale)))
		_z_range_stiff[z] = clampf(float(pp.get("local_range_stiffness", params.local_range_stiffness)), 0.0, 1.0)
		_z_grav[z] = float(pp.get("gravity_scale", params.gravity_scale))
		_z_wind[z] = clampf(float(pp.get("wind_scale", 1.0)), 0.0, 3.0)
		var nr_def: Dictionary = DEFAULT_NORMAL_RANGES[z]
		_z_use_min_nd[z] = 1.0 if bool(pp.get("use_min_normal_dist", nr_def.use_min_normal_dist)) else 0.0
		_z_min_nd[z] = clampf(float(pp.get("min_normal_dist", nr_def.min_normal_dist)), -0.30, 0.10)
		_z_use_max_nd[z] = 1.0 if bool(pp.get("use_max_normal_dist", nr_def.use_max_normal_dist)) else 0.0
		_z_max_nd[z] = clampf(float(pp.get("max_normal_dist", nr_def.max_normal_dist)), 0.0, 0.45)
		_z_nd_stiff[z] = clampf(float(pp.get("normal_stiffness", nr_def.normal_stiffness)), 0.0, 1.0)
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

	var accel_tail := Vector3(clampf(accel_local.x, -22.0, 22.0), clampf(accel_local.y * 0.36, -14.0, 10.0), clampf(accel_local.z, -22.0, 22.0))
	var z_bf0 := accel_local * 1.35 + grav_delta * 0.75 + grav_local * ((_z_grav[0] - 1.0) * 0.45)
	var z_bf1 := accel_local * 1.35 + grav_delta * 0.75 + grav_local * ((_z_grav[1] - 1.0) * 0.45)
	var z_bf2 := accel_tail * 1.10 + grav_delta * 0.65 + grav_local * ((_z_grav[2] - 1.0) * 0.45)
	var z_bf3 := accel_local * 1.35 + grav_delta * 0.75 + grav_local * ((_z_grav[3] - 1.0) * 0.45)
	var z_bf := [z_bf0, z_bf1, z_bf2, z_bf3]

	for _s in substeps:
		# 1. Verlet Integration + Local Range elastic return + skyward billowing lift on Front Bangs.
		for i in count:
			var im := p_inv_mass[i]
			if im <= 0.0:
				continue
			var z_i: int = p_zone[i]
			if _z_enabled[z_i] <= 0.5:
				p_pos[i] = p_rest[i]
				p_prev[i] = p_rest[i]
				continue
			var is_eve_bangs: bool = (z_i == Zone.FRONT_BANG)
			var is_side: bool = (z_i == Zone.SIDE_HAIR)
			var is_ponytail: bool = (z_i == Zone.PONYTAIL)
			var row_i: int = p_row[i]
			var vs: float = clampf(p_vtx_stiff[i] * _z_bang_alpha, 0.0, 1.0) if is_eve_bangs else 0.0
			var tail_slot := p_tail_slot[i]
			var phase := _clock * wfreq - float(row_i) * 0.65 + float(p_strand_id[i]) * (1.73 if is_ponytail else 1.17)
			var wind_z := w_str * _z_wind[z_i]
			var wind_i := Vector3.ZERO
			var wind_eff := 0.0
			if wind_z > 0.005:
				var w_wave := maxf(0.0, 0.72 + gust_amp * (0.65 * sin(phase) + 0.35 * cos(phase * 1.73)))
				wind_eff = wind_z * w_wave
				var t_gain := float(TAIL_GAINS[clampi(tail_slot, 0, 9)]) if is_ponytail else 1.0
				var w_mult := (0.14 * _z_side_scale) if is_side else (lerpf(1.35, 0.15, vs) if is_eve_bangs else ((0.55 if row_i <= 1 else (0.85 if row_i == 2 else 1.0)) * t_gain))
				wind_i = (wdir_l * w_wave + wside_l * (0.28 * gust_amp * sin(phase * 1.29))) * (wind_z * 9.2 * w_mult * p_alpha_wind[i])
				if is_ponytail and row_i >= 2:
					wind_i += wside_l * (wind_z * 1.45 * p_alpha_wind[i] * cos(phase * 0.87 + float(maxi(tail_slot, 0)) * 0.91) * clampf(float(row_i - 1) / 5.0, 0.0, 1.0))
			elif _z_range_stiff[z_i] < 0.20:
				var fl_mult := (0.20 * _z_side_scale) if is_side else (lerpf(0.85, 0.10, vs) if is_eve_bangs else 1.0)
				wind_i = wside_l * (0.22 * fl_mult * p_alpha_wind[i] * (1.0 - _z_range_stiff[z_i] / 0.20) * sin(_clock * 2.4 + float(p_strand_id[i]) * 1.3 - float(row_i) * 0.5))
			var drag_k := (0.25 * _z_side_scale) if is_side else (lerpf(4.2, 0.8, vs) if is_eve_bangs else 1.2)
			var drag_i := rel_air_l * (drag_k * p_alpha_wind[i])
			if is_eve_bangs and _z_bang_lift > 0.001:
				var lift_drive := wind_eff + fall_speed * 0.90
				if lift_drive > 0.005:
					var lift_mag := lift_drive * 7.8 * (1.0 - vs) * _z_bang_lift
					wind_i += (head_up_l * 0.82 + p_norm[i] * 0.42).normalized() * lift_mag
			var hang_k := 0.24 if is_ponytail else (0.02 if is_side else (0.03 if is_eve_bangs else 0.08))
			var hang := grav_local * (hang_k * _z_grav[z_i])
			var total_force_i: Vector3 = (z_bf[z_i] as Vector3) + hang + wind_i + drag_i
			var rs_z := _z_range_stiff[z_i]
			var restore_k := rs_z * 90.0
			if is_side:
				restore_k = maxf(rs_z, 0.40) * 150.0
			elif is_eve_bangs:
				restore_k = maxf(rs_z * 45.0, lerpf(2.2, 72.0, vs * vs))
			elif is_ponytail and row_i == 1:
				restore_k = maxf(rs_z * 90.0, 240.0)
			elif is_ponytail and row_i == 2:
				restore_k = maxf(rs_z * 90.0, 28.0)
			elif source_label == "tachy" and row_i == 1:
				restore_k = maxf(rs_z, 0.16) * 95.0
			restore_k = maxf(restore_k, p_alpha_restore[i])
			var cur := p_pos[i]
			var vel := (cur - p_prev[i]) * _z_step_keep[z_i]
			var restore := (p_rest[i] - cur) * restore_k
			p_prev[i] = cur
			p_pos[i] = cur + vel + (total_force_i * im + restore) * sub_dt2

		# 2. Flat-buffer Spring Constraint Iterations (btCloth::Spring::Run).
		for _it in iters:
			for li in _sl_cnt:
				var a := _sl_a[li]
				var b := _sl_b[li]
				var ima := p_inv_mass[a]
				var imb := p_inv_mass[b]
				var sum_im := ima + imb
				if sum_im <= 0.0:
					continue
				var za := p_zone[a]
				var lkind := _sl_kind[li]
				var k := _z_stiff[za]
				if lkind == 1:
					k = maxf(k, 0.88)
				elif lkind == 2:
					k = maxf(_z_lat[za], 0.35 if za == Zone.FRONT_BANG else 0.45)
				elif lkind == 3:
					var zb := p_zone[b]
					if za == Zone.SIDE_HAIR or zb == Zone.SIDE_HAIR:
						continue
					elif za == Zone.FRONT_BANG and zb == Zone.FRONT_BANG:
						var vs_ab := clampf(0.5 * (p_vtx_stiff[a] + p_vtx_stiff[b]) * _z_bang_alpha, 0.0, 1.0)
						k = maxf(_z_lat[za], lerpf(_z_bang_bend * 0.18, _z_bang_bend * 0.72, vs_ab))
					elif za == Zone.PONYTAIL and zb == Zone.PONYTAIL:
						k = _z_lat[za] * 0.65
					else:
						k = _z_lat[za]
				if k <= 0.001:
					continue
				var d := p_pos[b] - p_pos[a]
				var dl := d.length()
				if dl < 0.00001:
					continue
				var corr := (d / dl) * ((dl - _sl_len[li]) * k / sum_im)
				p_pos[a] += corr * ima
				p_pos[b] -= corr * imb

			for bi in _bl_cnt:
				var a := _bl_a[bi]
				var b := _bl_b[bi]
				var ima := p_inv_mass[a]
				var imb := p_inv_mass[b]
				var sum_im := ima + imb
				if sum_im <= 0.0:
					continue
				var za := p_zone[a]
				var bk := _z_bend[za]
				if za == Zone.FRONT_BANG or p_zone[b] == Zone.FRONT_BANG:
					var vs_b := clampf(0.5 * (p_vtx_stiff[a] + p_vtx_stiff[b]) * _z_bang_alpha, 0.0, 1.0)
					bk = maxf(bk, lerpf(_z_bang_bend * 0.25, _z_bang_bend * 0.90, vs_b))
				elif za == Zone.PONYTAIL or p_zone[b] == Zone.PONYTAIL:
					bk = maxf(bk, 0.22)
				if bk <= 0.001:
					continue
				var d := p_pos[b] - p_pos[a]
				var dl := d.length()
				if dl < 0.00001:
					continue
				var corr := (d / dl) * ((dl - _bl_len[bi]) * bk * 0.5 / sum_im)
				p_pos[a] += corr * ima
				p_pos[b] -= corr * imb

			for ti in _tl_cnt:
				var idx := _tl_idx[ti]
				var zs := _z_stretch[p_zone[idx]]
				if zs <= 0.001:
					continue
				var d := p_pos[idx] - p_pos[_tl_anchor[ti]]
				var max_l := _tl_max_len[ti]
				var dl2 := d.length_squared()
				if dl2 > max_l * max_l and dl2 > 1e-10:
					var dl := sqrt(dl2)
					p_pos[idx] -= (d / dl) * ((dl - max_l) * zs)

		# 2b. Smooth relative anti-kink arc on Front Bangs & alpha-locked temple guard on Side Hair.
		for st in strands:
			var sz: int = int(st.zone)
			if sz == Zone.SIDE_HAIR:
				var l_ids: Array = st.left_ids
				var r_ids: Array = st.right_ids
				for rail_v in [l_ids, r_ids]:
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
						var tip_lim := minf(p_max_dist[tip_id] * _z_range_scale[sz], 0.014 * _z_side_scale if p_max_dist[tip_id] <= 0.0145 else p_max_dist[tip_id] * _z_side_scale)
						var rest_dir := (p_rest[tip_id] - p_rest[base_id]).normalized()
						var seg_l := p_rest[base_id].distance_to(p_rest[tip_id])
						var max_ang := deg_to_rad(12.0 * _z_side_scale if p_max_dist[tip_id] <= 0.0145 else lerpf(12.0, 28.0, clampf(tip_lim / 0.085, 0.0, 1.0)))
						var d_tip := _clamp_dir_cone(p_pos[tip_id] - p_pos[base_id], rest_dir, max_ang)
						var cand := p_pos[base_id] + d_tip * seg_l
						p_pos[tip_id] = p_rest[tip_id] + (cand - p_rest[tip_id]).limit_length(tip_lim)
			elif sz == Zone.FRONT_BANG and _z_enabled[sz] > 0.5:
				_clamp_rail_arc(st.left_ids, _z_bang_rad, _z_bang_alpha, head_up_l)
				_clamp_rail_arc(st.right_ids, _z_bang_rad, _z_bang_alpha, head_up_l)

		# 3. Alternating projection: body/arm colliders & Local Range <-> pairwise chain separation.
		_project_colliders_and_range(clearance, false)
		_separate_chain_groups(true, 2)
		_project_colliders_and_range(clearance, true)
		_separate_chain_groups(false, 1)
		_project_colliders_and_range(clearance, true)

	for i in count:
		if p_inv_mass[i] <= 0.0:
			continue
		var gap := p_pos[i].dot(p_norm[i]) - p_support[i]
		_min_gap_seen = minf(_min_gap_seen, gap)
		_peak_seen = maxf(_peak_seen, p_pos[i].distance_to(p_rest[i]))

	_apply_to_skeleton()
	_draw_debug(head_world)
	last_solve_us = Time.get_ticks_usec() - _t0

func _apply_to_skeleton() -> void:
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
		var cur_basis := _make_ribbon_basis(r0 - l0, c1 - c0, rf.z)
		var rot_b := cur_basis * rf.transposed()
		rig.set_bone_global_pose(_bone_idx[k], head_pose * Transform3D(rot_b * _bone_rloc_b[k], c0 + rot_b * _bone_roff[k]))

func _zone_border_color(z: int, strand_id: int = -1) -> Color:
	if z == Zone.FRONT_BANG:
		return Color(1.0, 0.54, 0.68, 0.94)
	if z == Zone.SIDE_HAIR:
		return Color(0.32, 0.96, 0.66, 0.94)
	if z == Zone.PONYTAIL and strand_id >= 0:
		var slot := _tail_strand_ids.find(strand_id)
		var pal := [
			Color("38e8ff"), Color("5caeff"), Color("7f8cff"), Color("3cf2a8"), Color("9ef048"),
			Color("ffda47"), Color("ff9e42"), Color("ff6b78"), Color("f062d4"), Color("b37cff"),
		]
		if slot >= 0 and slot < pal.size():
			var pc: Color = pal[slot]
			pc.a = 0.95
			return pc
	return Color(0.28, 0.95, 1.0, 0.92)

func _draw_debug(head_world: Transform3D) -> void:
	var show := bool(params.debug_sim_mesh)
	debug_mesh.visible = show
	if not show:
		return
	_imm.clear_surfaces()

	# Surface 0: Translucent uniform quad-card strip fills.
	var sel_z: int = int(NAME_TO_ZONE[selected_part]) if NAME_TO_ZONE.has(selected_part) else -1
	if not sim_quads.is_empty():
		_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for q in sim_quads:
			var qz: int = int(q.zone)
			var qa_id: int = int(q.a)
			var dim_k: float = 0.22 if (sel_z >= 0 and qz != sel_z) else 1.0
			var fc := Color(0.95, 0.48, 0.68, 0.18 * dim_k) if qz == Zone.FRONT_BANG else (Color(0.26, 0.92, 0.64, 0.16 * dim_k) if qz == Zone.SIDE_HAIR else Color(0.20, 0.86, 0.96, 0.14 * dim_k))
			if qz == Zone.PONYTAIL:
				var bc := _zone_border_color(qz, p_strand_id[qa_id])
				fc = Color(bc.r, bc.g, bc.b, 0.22 * dim_k)
			var pa := head_world * p_pos[qa_id]
			var pb := head_world * p_pos[int(q.b)]
			var pc := head_world * p_pos[int(q.c)]
			var pd := head_world * p_pos[int(q.d)]
			for v in [pa, pb, pc, pa, pc, pd]:
				_imm.surface_set_color(fc)
				_imm.surface_add_vertex(v)
		_imm.surface_end()

	# Surface 1: Crisp rectangular quad borders, subtle shear diagonals, cohesion links, markers, and colliders.
	_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	var col_shear := Color(1.0, 0.78, 0.35, 0.28)
	var col_coh := Color(1.0, 0.68, 0.25, 0.42)
	for li in _sl_cnt:
		var a := _sl_a[li]
		var b := _sl_b[li]
		var lkind := _sl_kind[li]
		var az := p_zone[a]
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
		_imm.surface_add_vertex(head_world * p_pos[a])
		_imm.surface_set_color(c)
		_imm.surface_add_vertex(head_world * p_pos[b])

	var r := 0.007
	for i in p_pos.size():
		var wp := head_world * p_pos[i]
		var zi := p_zone[i]
		var mc := Color.WHITE if p_inv_mass[i] <= 0.0 else Color("ff9248")
		if show_stiff_overlay or zi == Zone.FRONT_BANG:
			var sv := clampf(p_vtx_stiff[i], 0.0, 1.0)
			mc = Color(0.10, 0.62, 1.0).lerp(Color(0.18, 0.92, 0.62).lerp(Color(1.0, 0.24, 0.20), clampf((sv - 0.45) / 0.55, 0.0, 1.0)), clampf(sv / 0.55, 0.0, 1.0))
		elif zi == Zone.SIDE_HAIR:
			mc = Color(0.25, 0.98, 0.66) if p_inv_mass[i] > 0.0 else Color.WHITE
		if sel_z >= 0 and zi != sel_z:
			mc.a *= 0.22
		for ax in [Vector3.RIGHT * r, Vector3.UP * r, Vector3.BACK * r]:
			_imm.surface_set_color(mc)
			_imm.surface_add_vertex(wp - ax)
			_imm.surface_set_color(mc)
			_imm.surface_add_vertex(wp + ax)

	# Bright white anchor cross at rigid ponytail hair-tie bone (Ab-TL-HairB01).
	if _tail_tie_bone >= 0:
		var tie_w := head_world * _tail_tie_rest.origin
		var tr := 0.018
		for ax in [Vector3.RIGHT * tr, Vector3.UP * tr, Vector3.BACK * tr]:
			_imm.surface_set_color(Color.WHITE)
			_imm.surface_add_vertex(tie_w - ax)
			_imm.surface_set_color(Color.WHITE)
			_imm.surface_add_vertex(tie_w + ax)

	# Emerald wireframe capsules for torso and L/R arm colliders.
	var col_cap := Color(0.22, 0.96, 0.56, 0.78)
	var all_caps: Array[Dictionary] = [{"a": _live_ta, "b": _live_tb, "r": 0.130}]
	all_caps.append_array(_live_arm_capsules)
	for cap in all_caps:
		var wa: Vector3 = head_world * (cap.a as Vector3)
		var wb: Vector3 = head_world * (cap.b as Vector3)
		var cr: float = float(cap.r)
		var axis := (wb - wa).normalized()
		if axis.is_zero_approx():
			continue
		var ref_up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
		var u := axis.cross(ref_up).normalized() * cr
		var v := axis.cross(u).normalized() * cr
		for off in [u, -u, v, -v]:
			_imm.surface_set_color(col_cap)
			_imm.surface_add_vertex(wa + off)
			_imm.surface_set_color(col_cap)
			_imm.surface_add_vertex(wb + off)
		for center in [wa, wb]:
			var segs := 10
			for s in segs:
				var a0 := TAU * float(s) / float(segs)
				var a1 := TAU * float(s + 1) / float(segs)
				_imm.surface_set_color(col_cap)
				_imm.surface_add_vertex(center + u * cos(a0) + v * sin(a0))
				_imm.surface_set_color(col_cap)
				_imm.surface_add_vertex(center + u * cos(a1) + v * sin(a1))
	_imm.surface_end()

func arm_collider_count() -> int:
	return _live_arm_capsules.size()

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
			for r in range(2, rows):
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
		if p_zone[i] != Zone.PONYTAIL or p_row[i] < 2:
			continue
		for cap in _live_arm_capsules:
			var cp := _closest_on_seg(p_pos[i], cap.a, cap.b)
			min_c = minf(min_c, p_pos[i].distance_to(cp) - float(cap.r))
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

func max_side_root_disp_mm() -> float:
	var mx := 0.0
	for i in p_pos.size():
		if p_zone[i] == Zone.SIDE_HAIR and p_row[i] <= 2:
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
		var rs := maxf(0.05, float(part_params[zi].local_range_scale)) if part_params.has(zi) else maxf(0.05, float(params.local_range_scale))
		var d := p - p_rest[i]
		if d.length() > p_max_dist[i] * rs + 0.0025:
			errs += 1
		if p.dot(p_norm[i]) - p_support[i] < clearance - 0.0001:
			errs += 1
	return errs
