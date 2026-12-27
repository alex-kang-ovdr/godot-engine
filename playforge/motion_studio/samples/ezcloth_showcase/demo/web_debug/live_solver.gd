extends RefCounted

# Browser and desktop share the same GDExtension, topology and input motion.
const Paragon = preload("res://scripts/paragon_ten.gd")
const Ten = preload("res://scripts/ten.gd")
const TenSkin = preload("ten_skin.gd")
const CapeSkin = preload("cape_skin.gd")
const Waist = preload("shogun_waist.gd")
const GideonSkin = preload("gideon_cloth_skin.gd")
const CountessHair = preload("countess_hair_skin.gd")
const PatchContact = preload("patch_contact.gd")
const Panels = preload("shogun_panels.gd")
const ShogunProfile = preload("res://scripts/ezcloth_profiles/shogun.gd")
const ViewerProfile = preload("res://scripts/ezcloth_profiles/viewers.gd")
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
const DT := 1.0/60.0
const JUMP_GRAVITY := ViewerProfile.LIVE_JUMP.gravity
const JUMP_VELOCITY := ViewerProfile.LIVE_JUMP.velocity
const DEFAULT_ALPHA_CURVE := ShogunProfile.DEFAULT_GROUP_CURVE

const ODA_KEYS := ["oda_female_run", "oda_kick", "oda_female_jump"]
var model: RefCounted
var character_id := ""
var wind := Vector3.ZERO
var gravity_scale := 1.0
var _gravity: Array[Vector3] = []
var bone_mode := false
var bone_indices := PackedInt32Array()
var bone_weights := PackedFloat32Array()
var bone_count := 0
var ten_skin: TenSkin = null
var cape: CapeSkin
var waist: Waist
var gideon_skin: GideonSkin
var countess_hair: CountessHair
var _patch_contact: PatchContact
var armor: Panels
var segments := ShogunProfile.DEFAULT_SEGMENTS
var radius_scale := ShogunProfile.DEFAULT_COLLIDER_RADIUS_SCALE
var _tuning: Dictionary = {}
var _tuning_ready := false
var _resume_reset := false
var jump_y := 0.0
var jump_vy := 0.0
var jump_active := false

var selected_part := "all"
var main_enabled := ViewerProfile.LIVE_DEFAULTS.enabled
var main_enable_standard := ViewerProfile.LIVE_DEFAULTS.enable_standard
var main_enable_stretch := ViewerProfile.LIVE_DEFAULTS.enable_stretch
var main_enable_bend := ViewerProfile.LIVE_DEFAULTS.enable_bend
var main_enable_stitch := ViewerProfile.LIVE_DEFAULTS.enable_stitch
var main_enable_local_range := ViewerProfile.LIVE_DEFAULTS.enable_local_range
var main_enable_collision := ViewerProfile.LIVE_DEFAULTS.enable_collision
var main_collision_active := ViewerProfile.LIVE_DEFAULTS.collision_active
var main_wind_scale := ViewerProfile.LIVE_DEFAULTS.wind_scale
var main_use_curve := ViewerProfile.LIVE_DEFAULTS.use_curve
var main_curve := DEFAULT_ALPHA_CURVE.duplicate(true)
var main_use_max_nd := ViewerProfile.LIVE_DEFAULTS.use_max_nd
var main_max_nd := ViewerProfile.LIVE_DEFAULTS.max_nd
var main_use_min_nd := ViewerProfile.LIVE_DEFAULTS.use_min_nd
var main_min_nd := ViewerProfile.LIVE_DEFAULTS.min_nd
var main_normal_stiffness := ViewerProfile.LIVE_DEFAULTS.normal_stiffness
var main_lateral_stiffness := ViewerProfile.LIVE_DEFAULTS.lateral_stiffness
var main_shear_stiffness := ViewerProfile.LIVE_DEFAULTS.shear_stiffness
var main_stretch_limit := ViewerProfile.LIVE_DEFAULTS.stretch_limit
var main_compression_limit := ViewerProfile.LIVE_DEFAULTS.compression_limit
var main_standard_use_substep := ViewerProfile.LIVE_DEFAULTS.standard_use_substep
var main_stretch_rigid_factor := ViewerProfile.LIVE_DEFAULTS.stretch_rigid_factor
var main_stretch_use_substep := ViewerProfile.LIVE_DEFAULTS.stretch_use_substep
var main_bend_curvature := ViewerProfile.LIVE_DEFAULTS.bend_curvature
var main_bend_flatness := ViewerProfile.LIVE_DEFAULTS.bend_flatness
var main_bend_max_angle_deg := ViewerProfile.LIVE_DEFAULTS.bend_max_angle_deg
var main_bend_use_substep := ViewerProfile.LIVE_DEFAULTS.bend_use_substep
var main_stitch_stiffness := ViewerProfile.LIVE_DEFAULTS.stitch_stiffness
var main_allowed_stitch_distance := ViewerProfile.LIVE_DEFAULTS.allowed_stitch_distance
var main_stitch_use_substep := ViewerProfile.LIVE_DEFAULTS.stitch_use_substep
var main_local_range_max_cm := ViewerProfile.LIVE_DEFAULTS.local_range_max_cm
var main_pin_mode := ViewerProfile.LIVE_DEFAULTS.pin_mode
var main_fixed_vertex_alpha := ViewerProfile.LIVE_DEFAULTS.fixed_vertex_alpha
var main_top_pin_band := ViewerProfile.LIVE_DEFAULTS.top_pin_band
var main_particle_mass := ViewerProfile.LIVE_DEFAULTS.particle_mass
var main_double_sided := ViewerProfile.LIVE_DEFAULTS.double_sided
var main_dummy_bone_length := ViewerProfile.LIVE_DEFAULTS.dummy_bone_length
var main_limit_angle := ViewerProfile.LIVE_DEFAULTS.limit_angle
var main_use_mesh_topology := ViewerProfile.LIVE_DEFAULTS.use_mesh_topology
var main_use_substep_collidable := ViewerProfile.LIVE_DEFAULTS.use_substep_collidable
var main_use_fixed_timestep := ViewerProfile.LIVE_DEFAULTS.use_fixed_timestep
var main_target_framerate := ViewerProfile.LIVE_DEFAULTS.target_framerate
var main_teleport_velocity := ViewerProfile.LIVE_DEFAULTS.teleport_velocity
var main_reset_after_teleport := ViewerProfile.LIVE_DEFAULTS.reset_after_teleport
var main_use_blend_translation := ViewerProfile.LIVE_DEFAULTS.use_blend_translation
var main_min_translation_blend := ViewerProfile.LIVE_DEFAULTS.min_translation_blend
var main_max_translation_blend := ViewerProfile.LIVE_DEFAULTS.max_translation_blend
var main_simulation_method := ViewerProfile.LIVE_DEFAULTS.simulation_method
var main_iterations := ViewerProfile.LIVE_DEFAULTS.iterations
var main_substeps := ViewerProfile.LIVE_DEFAULTS.substeps
var main_slow_motion_factor := ViewerProfile.LIVE_DEFAULTS.slow_motion_factor
var main_spring_curves := _default_spring_curves()
var straps_enabled := ViewerProfile.LIVE_DEFAULTS.enabled
var straps_enable_standard := ViewerProfile.LIVE_DEFAULTS.enable_standard
var straps_enable_stretch := ViewerProfile.LIVE_DEFAULTS.enable_stretch
var straps_enable_bend := ViewerProfile.LIVE_DEFAULTS.enable_bend
var straps_enable_stitch := ViewerProfile.LIVE_DEFAULTS.enable_stitch
var straps_enable_local_range := ViewerProfile.LIVE_DEFAULTS.enable_local_range
var straps_enable_collision := ViewerProfile.LIVE_DEFAULTS.enable_collision
var straps_collision_active := ViewerProfile.LIVE_DEFAULTS.collision_active
var straps_wind_scale := ViewerProfile.LIVE_DEFAULTS.wind_scale
var straps_gravity_scale := ViewerProfile.LIVE_DEFAULTS.gravity_scale
var straps_use_curve := ViewerProfile.LIVE_DEFAULTS.use_curve
var straps_curve := DEFAULT_ALPHA_CURVE.duplicate(true)
var straps_spring_curves := _default_spring_curves()
var straps_tuning: Dictionary = {}
var strap_defaults: Array[Dictionary] = []
var ten_parts: Array[Dictionary] = []
var ten_active_shapes: Array = []
var ten_debug_panels: Array = []
var ten_sim_alpha := PackedFloat32Array()
var ten_sim_depth_t := PackedFloat32Array()
var ten_sim_part_idx := PackedInt32Array()
var _sim_triangles := PackedInt32Array()
var stage_yaw := 0.0
var stage_jump_y := 0.0
var ground_plane_enabled := true
var ground_plane_y := 0.0

func get_ground_plane_local_y() -> float:
	return ground_plane_y - stage_jump_y
var main_default_depth_t := PackedFloat32Array()
var main_available_root_bones: Array = []
var main_default_root_bones: Array = []
var main_root_bones: Array = []
var main_root_bones_custom := false
var main_custom_alpha := PackedFloat32Array()
var main_custom_travel := PackedFloat32Array()
var straps_available_root_bones: Array = []
var straps_default_root_bones: Array = []
var straps_root_bones: Array = []
var _last_ten_skin: Array[Transform3D] = []

static func eval_alpha_curve(t: float, curve: Dictionary) -> float:
	return Panels.eval_alpha_curve(t, curve)

static func sanitize_curve(curve: Dictionary, base: Dictionary) -> Dictionary:
	return Panels.sanitize_curve(curve, base)

static func eval_spring_curve(t: float, curve: Dictionary) -> float:
	return Panels.eval_spring_curve(t, curve)

static func sanitize_spring_curve(curve: Dictionary, base: Dictionary = Panels.DEFAULT_SPRING_CURVE) -> Dictionary:
	return Panels.sanitize_spring_curve(curve, base)

static func mean_spring_curve(curve: Dictionary) -> float:
	return Panels.mean_spring_curve(curve)

static func is_flat_spring_curve(curve: Dictionary) -> bool:
	return absf(float(curve.get("root_y", 1.0)) - 1.0) < 0.001 and absf(float(curve.get("mid_y", 1.0)) - 1.0) < 0.001 and absf(float(curve.get("tip_y", 1.0)) - 1.0) < 0.001

static func _default_spring_curves() -> Dictionary:
	return {
		"standard_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
		"stretch_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
		"bend_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
		"stitch_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
		"local_range_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
		"collision_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
	}

# 깊이(depth_t)와 충돌 활성 그래프(>=0.5)를 입자별 0/1 충돌 마스크 배열로 변환한다.
static func _eval_collision_mask(depth_arr: PackedFloat32Array, alpha_arr: PackedFloat32Array, en_col: bool, col_act: float, col_cv: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(depth_arr.size())
	for i in depth_arr.size():
		var movable := i >= alpha_arr.size() or alpha_arr[i] > 0.01
		var on := en_col and movable and (eval_spring_curve(depth_arr[i], col_cv) * col_act >= 0.5)
		out[i] = 1.0 if on else 0.0
	return out

static func _normalize_legacy_patch(raw: Dictionary) -> Dictionary:
	var out := raw.duplicate()
	if out.has("solve_stitch") and not out.has("stitch_stiffness"):
		out["stitch_stiffness"] = out["solve_stitch"]
		if not out.has("enable_stitch") and float(out["solve_stitch"]) > 0.001:
			out["enable_stitch"] = true
	if out.has("distance_max_cm") and not out.has("local_range_max_cm"):
		out["local_range_max_cm"] = out["distance_max_cm"]
	return out

static func _is_ten_style_id(id: String) -> bool:
	return id.begins_with("ten_") or id.begins_with("toon_")

static func _build_stitch_pairs(indices: PackedInt32Array, verts: PackedVector3Array) -> Array:
	var edge_cnt := {}
	for k in range(0, indices.size() - 2, 3):
		var t := [indices[k], indices[k + 1], indices[k + 2]]
		for j in 3:
			var a := int(t[j])
			var b := int(t[(j + 1) % 3])
			var ek := Vector2i(mini(a, b), maxi(a, b))
			edge_cnt[ek] = int(edge_cnt.get(ek, 0)) + 1
	var out: Array = []
	for ek in edge_cnt:
		if int(edge_cnt[ek]) == 1 and ek.x >= 0 and ek.y >= 0 and ek.x < verts.size() and ek.y < verts.size():
			out.append([ek.x, ek.y, verts[ek.x].distance_to(verts[ek.y])])
	return out

func configure(id: String, folder: String) -> bool:
	_patch_contact = null
	var path := folder.path_join(id + ".json")
	character_id = id
	_gravity.clear()
	wind = Vector3.ZERO
	gravity_scale = 1.0
	radius_scale = 1.0
	_tuning.clear()
	_tuning_ready = false
	_resume_reset = false
	jump_y = 0.0
	jump_vy = 0.0
	jump_active = false
	selected_part = "all"
	main_enabled = ViewerProfile.LIVE_DEFAULTS.enabled
	main_enable_standard = ViewerProfile.LIVE_DEFAULTS.enable_standard
	main_enable_stretch = ViewerProfile.LIVE_DEFAULTS.enable_stretch
	main_enable_bend = ViewerProfile.LIVE_DEFAULTS.enable_bend
	main_enable_stitch = ViewerProfile.LIVE_DEFAULTS.enable_stitch
	main_enable_local_range = ViewerProfile.LIVE_DEFAULTS.enable_local_range
	main_wind_scale = ViewerProfile.LIVE_DEFAULTS.wind_scale
	main_use_curve = ViewerProfile.LIVE_DEFAULTS.use_curve
	main_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
	main_use_max_nd = ViewerProfile.LIVE_DEFAULTS.use_max_nd
	main_max_nd = ViewerProfile.LIVE_DEFAULTS.max_nd
	main_use_min_nd = ViewerProfile.LIVE_DEFAULTS.use_min_nd
	main_min_nd = ViewerProfile.LIVE_DEFAULTS.min_nd
	main_normal_stiffness = ViewerProfile.LIVE_DEFAULTS.normal_stiffness
	main_lateral_stiffness = ViewerProfile.LIVE_DEFAULTS.lateral_stiffness
	main_shear_stiffness = ViewerProfile.LIVE_DEFAULTS.shear_stiffness
	main_stretch_limit = ViewerProfile.LIVE_DEFAULTS.stretch_limit
	main_compression_limit = ViewerProfile.LIVE_DEFAULTS.compression_limit
	main_standard_use_substep = ViewerProfile.LIVE_DEFAULTS.standard_use_substep
	main_stretch_rigid_factor = ViewerProfile.LIVE_DEFAULTS.stretch_rigid_factor
	main_stretch_use_substep = ViewerProfile.LIVE_DEFAULTS.stretch_use_substep
	main_bend_curvature = ViewerProfile.LIVE_DEFAULTS.bend_curvature
	main_bend_flatness = ViewerProfile.LIVE_DEFAULTS.bend_flatness
	main_bend_max_angle_deg = ViewerProfile.LIVE_DEFAULTS.bend_max_angle_deg
	main_bend_use_substep = ViewerProfile.LIVE_DEFAULTS.bend_use_substep
	main_stitch_stiffness = ViewerProfile.LIVE_DEFAULTS.stitch_stiffness
	main_allowed_stitch_distance = ViewerProfile.LIVE_DEFAULTS.allowed_stitch_distance
	main_stitch_use_substep = ViewerProfile.LIVE_DEFAULTS.stitch_use_substep
	main_local_range_max_cm = ViewerProfile.LIVE_DEFAULTS.local_range_max_cm
	main_pin_mode = ViewerProfile.LIVE_DEFAULTS.pin_mode
	main_fixed_vertex_alpha = ViewerProfile.LIVE_DEFAULTS.fixed_vertex_alpha
	main_top_pin_band = ViewerProfile.LIVE_DEFAULTS.top_pin_band
	main_particle_mass = ViewerProfile.LIVE_DEFAULTS.particle_mass
	main_double_sided = ViewerProfile.LIVE_DEFAULTS.double_sided
	main_dummy_bone_length = ViewerProfile.LIVE_DEFAULTS.dummy_bone_length
	main_limit_angle = ViewerProfile.LIVE_DEFAULTS.limit_angle
	main_use_mesh_topology = ViewerProfile.LIVE_DEFAULTS.use_mesh_topology
	main_use_substep_collidable = ViewerProfile.LIVE_DEFAULTS.use_substep_collidable
	main_use_fixed_timestep = ViewerProfile.LIVE_DEFAULTS.use_fixed_timestep
	main_target_framerate = ViewerProfile.LIVE_DEFAULTS.target_framerate
	main_teleport_velocity = ViewerProfile.LIVE_DEFAULTS.teleport_velocity
	main_reset_after_teleport = ViewerProfile.LIVE_DEFAULTS.reset_after_teleport
	main_use_blend_translation = ViewerProfile.LIVE_DEFAULTS.use_blend_translation
	main_min_translation_blend = ViewerProfile.LIVE_DEFAULTS.min_translation_blend
	main_max_translation_blend = ViewerProfile.LIVE_DEFAULTS.max_translation_blend
	main_simulation_method = ViewerProfile.LIVE_DEFAULTS.simulation_method
	main_iterations = ViewerProfile.LIVE_DEFAULTS.iterations
	main_substeps = ViewerProfile.LIVE_DEFAULTS.substeps
	main_slow_motion_factor = ViewerProfile.LIVE_DEFAULTS.slow_motion_factor
	main_spring_curves = _default_spring_curves()
	straps_enabled = ViewerProfile.LIVE_DEFAULTS.enabled
	straps_enable_standard = ViewerProfile.LIVE_DEFAULTS.enable_standard
	straps_enable_stretch = ViewerProfile.LIVE_DEFAULTS.enable_stretch
	straps_enable_bend = ViewerProfile.LIVE_DEFAULTS.enable_bend
	straps_enable_stitch = ViewerProfile.LIVE_DEFAULTS.enable_stitch
	straps_enable_local_range = ViewerProfile.LIVE_DEFAULTS.enable_local_range
	straps_wind_scale = ViewerProfile.LIVE_DEFAULTS.wind_scale
	straps_gravity_scale = ViewerProfile.LIVE_DEFAULTS.gravity_scale
	straps_use_curve = ViewerProfile.LIVE_DEFAULTS.use_curve
	straps_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
	straps_spring_curves = _default_spring_curves()
	straps_tuning.clear()
	strap_defaults.clear()
	ten_parts.clear()
	ten_active_shapes.clear()
	ten_debug_panels.clear()
	ten_sim_alpha = PackedFloat32Array()
	ten_sim_depth_t = PackedFloat32Array()
	ten_sim_part_idx = PackedInt32Array()
	_sim_triangles = PackedInt32Array()
	stage_yaw = 0.0
	stage_jump_y = 0.0
	ground_plane_enabled = true
	ground_plane_y = 0.0
	main_default_depth_t = PackedFloat32Array()
	main_available_root_bones.clear()
	main_default_root_bones.clear()
	main_root_bones.clear()
	main_root_bones_custom = false
	main_custom_alpha = PackedFloat32Array()
	main_custom_travel = PackedFloat32Array()
	straps_available_root_bones.clear()
	straps_default_root_bones.clear()
	straps_root_bones.clear()
	_last_ten_skin.clear()
	cape = null
	waist = null
	gideon_skin = null
	countess_hair = null
	armor = null
	ten_skin = null
	bone_count = 0
	bone_indices = PackedInt32Array()
	bone_weights = PackedFloat32Array()
	if _is_ten_style_id(id):
		var ten := Ten.new()
		var use_proxy := FileAccess.file_exists(path.get_basename() + ".proxy.json")
		if not ten.load_character(path, false, true, use_proxy):
			return false
		for part in ten.parts:
			if part.has("motion"):
				var g: Array = part.cloth.settings.constraintProfile.gravity
				_gravity.append(Vector3(g[0], g[1], g[2]))
			elif part.has("ribbons"):
				_gravity.append(part.ribbons[0].cloth.acceleration)
			else:
				_gravity.append(part.cloth.acceleration)
			var is_hair: bool = part.kind == "hair"
			var s_def: Dictionary = (part.settings if part.has("settings") else part.cloth.settings).duplicate(true)
			var verts: PackedVector3Array = part.proxy.vertices if part.has("proxy") else part.vertices
			var min_y := INF
			var max_y := -INF
			for v in verts:
				min_y = minf(min_y, v.y)
				max_y = maxf(max_y, v.y)
			var span_y := maxf(max_y - min_y, 0.001)
			var depth_t := PackedFloat32Array()
			depth_t.resize(verts.size())
			for vi in verts.size():
				depth_t[vi] = clampf((max_y - verts[vi].y) / span_y, 0.0, 1.0)
			var r_alphas: Array = []
			if part.has("ribbons"):
				var a_cfg: Dictionary = s_def.get("vertexAlphaA", {"x": 0.15, "y": 0.5})
				var b_cfg: Dictionary = s_def.get("vertexAlphaB", {"x": 0.3, "y": 1.0})
				for ribbon in part.ribbons:
					var ra := PackedFloat32Array()
					for ri in ribbon.centers.size():
						var t_r := float(ri) / float(ribbon.ids.size())
						var w_r := remap(t_r, 0.0, float(a_cfg.x), 0.0, float(a_cfg.y)) if t_r < float(a_cfg.x) else remap(minf(t_r, float(b_cfg.x)), float(a_cfg.x), float(b_cfg.x), float(a_cfg.y), float(b_cfg.y))
						ra.append_array([w_r, w_r, w_r])
					r_alphas.append(ra)
			var def_al_tp: PackedFloat32Array = (part.proxy.alpha if part.has("proxy") else part.alpha as PackedFloat32Array).duplicate()
			var def_tr_tp: PackedFloat32Array = (part.proxy.travelCm if part.has("proxy") else PackedFloat32Array(s_def.get("travelCm", []))).duplicate()
			var rb_info_tp: Dictionary
			if part.has("ribbons"):
				var r_chains: Array = []
				for rib in part.ribbons:
					r_chains.append(rib.ids)
				rb_info_tp = _build_chain_root_bone_options(ten.bones, ten.rest, r_chains)
			else:
				var j_tp: PackedInt32Array = part.proxy.joints if part.has("proxy") else part.joints
				var w_tp: PackedFloat32Array = part.proxy.weights if part.has("proxy") else part.weights
				var fb_names: Array = ["Head", "UpperTorso02", "LeftUpperArm", "RightUpperArm"] if is_hair else ["UpperTorso02", "UpperTorso01", "LowerTorso", "LeftUpperLeg", "RightUpperLeg"]
				rb_info_tp = _build_mesh_root_bone_options(ten.bones, ten.rest, j_tp, w_tp, def_al_tp, 0.01, fb_names)
			var idx_tp_s: PackedInt32Array = part.proxy.indices if part.has("proxy") else part.indices
			ten_parts.append({
				"id": "hair" if is_hair else "skirt",
				"label": "헤어" if is_hair else ("원피스" if str(part.name).begins_with("F_CS_") else "스커트"),
				"enabled": true,
				"enable_standard": true,
				"enable_stretch": true,
				"enable_bend": true,
				"enable_stitch": false,
				"enable_local_range": true,
				"enable_collision": true,
				"collision_active": 1.0,
				"stiffness": float(s_def.get("standardStiffness", ViewerProfile.LIVE_TEN_FALLBACKS.standardStiffness)),
				"lateral_stiffness": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.lateral_stiffness,
				"shear_stiffness": 1.0,
				"stretch_limit": 1.0,
				"compression_limit": 1.0,
				"standard_use_substep": false,
				"stretch_stiffness": float(s_def.get("stretchStiffness", ViewerProfile.LIVE_TEN_FALLBACKS.stretchStiffness)),
				"allowed_stretch": float(s_def.get("allowedStretch", ViewerProfile.LIVE_TEN_FALLBACKS.allowedStretch)),
				"stretch_rigid_factor": 0.0,
				"stretch_use_substep": false,
				"bend_stiffness": float(s_def.get("bendStiffness", ViewerProfile.LIVE_TEN_FALLBACKS.bendStiffness)),
				"bend_curvature": 1.0,
				"bend_flatness": 0.0,
				"bend_max_angle_deg": 180.0,
				"bend_use_substep": false,
				"stitch_stiffness": 0.0,
				"allowed_stitch_distance": 0.05,
				"stitch_use_substep": false,
				"damping": float(s_def.get("damping", ViewerProfile.LIVE_TEN_FALLBACKS.damping)),
				"particle_friction": float(s_def.get("particleFriction", ViewerProfile.LIVE_TEN_FALLBACKS.particleFriction)),
				"particle_radius": float(s_def.get("particleRadius", ViewerProfile.LIVE_TEN_FALLBACKS.particleRadius)),
				"world_damp_loc": float(s_def.get("worldDampingLocation", ViewerProfile.LIVE_TEN_FALLBACKS.worldDampingLocation)),
				"world_damp_rot": float(s_def.get("worldDampingRotation", ViewerProfile.LIVE_TEN_FALLBACKS.worldDampingRotation)),
				"local_range_scale": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.local_range_scale,
				"local_range_max_cm": -1.0,
				"local_range_stiffness": float(s_def.get("stiffness", ViewerProfile.LIVE_TEN_FALLBACKS.stiffness)),
				"use_min_normal_dist": false,
				"min_normal_dist": -0.04,
				"use_max_normal_dist": false,
				"max_normal_dist": 0.25,
				"normal_stiffness": 1.0,
				"pin_mode": 0,
				"fixed_vertex_alpha": int(s_def.get("fixedVertexAlpha", ViewerProfile.LIVE_TEN_FALLBACKS.fixedVertexAlpha)),
				"top_pin_band": 0.10,
				"particle_mass": float(s_def.get("particleMass", ViewerProfile.LIVE_TEN_FALLBACKS.particleMass)),
				"double_sided": bool(s_def.get("doubleSided", ViewerProfile.LIVE_TEN_FALLBACKS.doubleSided)),
				"dummy_bone_length": 0.0,
				"limit_angle": 180.0,
				"use_mesh_topology": true,
				"use_substep_collidable": true,
				"use_fixed_timestep": bool(s_def.get("useFixedTimeStep", ViewerProfile.LIVE_TEN_FALLBACKS.useFixedTimeStep)),
				"target_framerate": float(s_def.get("targetFramerate", ViewerProfile.LIVE_TEN_FALLBACKS.targetFramerate)),
				"teleport_velocity": float(s_def.get("teleportVelocity", ViewerProfile.LIVE_TEN_FALLBACKS.teleportVelocity)),
				"reset_after_teleport": bool(s_def.get("resetAfterTeleport", ViewerProfile.LIVE_TEN_FALLBACKS.resetAfterTeleport)),
				"use_blend_translation": false,
				"min_translation_blend": 0.0,
				"max_translation_blend": 1.0,
				"simulation_method": int(s_def.get("simulationMethod", ViewerProfile.LIVE_TEN_FALLBACKS.simulationMethod)),
				"iterations": 3,
				"substeps": int(s_def.get("subSteps", ViewerProfile.LIVE_TEN_FALLBACKS.subSteps)),
				"slow_motion_factor": 1.0,
				"gravity_scale": 1.0,
				"wind_scale": 1.0,
				"use_alpha_curve": false,
				"alpha_curve": DEFAULT_ALPHA_CURVE.duplicate(true),
				"standard_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
				"stretch_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
				"bend_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
				"stitch_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
				"local_range_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
				"collision_curve": Panels.DEFAULT_SPRING_CURVE.duplicate(true),
				"stitch_pairs": _build_stitch_pairs(idx_tp_s, verts),
				"default_settings": s_def,
				"default_alpha": def_al_tp,
				"default_travel": def_tr_tp,
				"depth_t": depth_t,
				"default_depth_t": depth_t.duplicate(),
				"ribbon_alphas": r_alphas,
				"available_root_bones": rb_info_tp.available,
				"default_root_bones": rb_info_tp.defaults,
				"root_bones": (rb_info_tp.defaults as Array).duplicate(),
				"root_bones_custom": false,
				"custom_alpha": PackedFloat32Array(),
				"custom_travel": PackedFloat32Array(),
			})
		model = ten
		var has_cloth_rig := false
		for part in ten.parts:
			if part.has("cloth_rig"):
				has_cloth_rig = true
				break
		if has_cloth_rig or id.begins_with("ten_"):
			var ts := TenSkin.new()
			if ts.build(ten, not has_cloth_rig):
				ten_skin = ts
				bone_count = ts.total_bones
				for ti in mini(ten_parts.size(), ts.per_part_counts.size()):
					ten_parts[ti]["planted_bone_count"] = ts.per_part_counts[ti]
		_sim_triangles = PackedInt32Array()
		var tri_off := 0
		for part in ten.parts:
			if part.has("ribbons"):
				for rib in part.ribbons:
					for t_i in rib.cloth.triangles:
						_sim_triangles.append(int(t_i) + tri_off)
					tri_off += rib.rest.size()
			elif part.has("proxy"):
				for t_i in part.proxy.indices:
					_sim_triangles.append(int(t_i) + tri_off)
				tri_off += part.proxy.vertices.size()
			else:
				for t_i in part.indices:
					_sim_triangles.append(int(t_i) + tri_off)
				tri_off += part.vertices.size()
	else:
		var actor := Paragon.new()
		var motion := folder.path_join(id + ".motion.json")
		if not FileAccess.file_exists(motion):
			motion = folder.path_join(id + ".oda.json")
		if not actor.load_character(path, motion):
			return false
		if actor.cloak_section.name == "M08_Cloak":
			cape = CapeSkin.new()
			if not cape.build(actor):
				return false
			bone_count = CapeSkin.COUNT
			bone_indices = cape.indices
			bone_weights = cape.weights
		elif id == "countess_shogun":
			waist = Waist.new()
			armor = Panels.new()
			if not waist.build(actor, actor.bone_names.size() + Panels.HAIR_BONES) or not armor.build(actor, segments):
				return false
			actor.collider_radius_scale = radius_scale
			bone_count = waist.rest.size()
			bone_indices = waist.indices
			bone_weights = waist.weights
		elif id == "gideon_default":
			gideon_skin = GideonSkin.new()
			if not gideon_skin.build(actor, actor.bone_names.size()):
				return false
			bone_count = gideon_skin.rest.size()
			bone_indices = gideon_skin.indices
			bone_weights = gideon_skin.weights
		elif id == "countess_default":
			countess_hair = CountessHair.new()
			if not countess_hair.build(actor, actor.bone_names.size()):
				return false
			bone_count = countess_hair.rest.size()
			bone_indices = countess_hair.indices
			bone_weights = countess_hair.weights
		else:
			bone_count = actor.cloak_bone_defs.size()
			bone_indices = actor.cloak_bone_skin_bones
			bone_weights = actor.cloak_bone_skin_weights
		_gravity.append(actor.cloak_cloth.acceleration)
		for ch in actor.strap_chains:
			_gravity.append(ch.cloth.acceleration)
			var sd: Dictionary = ch.cloth.settings.duplicate(true)
			var tr_arr: PackedFloat32Array = sd.travelCm.duplicate()
			var mask_arr := PackedFloat32Array()
			for dist in tr_arr:
				mask_arr.append(1.0 if dist > 0.0 else 0.0)
			strap_defaults.append({"settings": sd, "travelCm": tr_arr, "mask": mask_arr})
		if not actor.strap_chains.is_empty():
			var s0: Dictionary = strap_defaults[0].settings
			straps_tuning = {
				"stiffness": float(s0.get("standardStiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.standardStiffness)),
				"lateral_stiffness": 1.0,
				"stretch_stiffness": float(s0.get("stretchStiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.stretchStiffness)),
				"allowed_stretch": float(s0.get("allowedStretch", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.allowedStretch)),
				"bend_stiffness": float(s0.get("bendStiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.bendStiffness)),
				"damping": float(s0.get("damping", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.damping)),
				"particle_friction": float(s0.get("particleFriction", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.particleFriction)),
				"particle_radius": float(s0.get("particleRadius", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.particleRadius)),
				"world_damp_loc": float(s0.get("worldDampingLocation", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.worldDampingLocation)),
				"world_damp_rot": float(s0.get("worldDampingRotation", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.worldDampingRotation)),
				"local_range_scale": 1.0,
				"local_range_stiffness": float(s0.get("stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.stiffness)),
				"use_min_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.use_min_normal_dist,
				"min_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.min_normal_dist,
				"use_max_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.use_max_normal_dist,
				"max_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.max_normal_dist,
				"normal_stiffness": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.normal_stiffness,
				"iterations": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.iterations,
				"substeps": int(s0.get("subSteps", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.subSteps)),
			}
		model = actor
		_sim_triangles = actor.sim_indices.duplicate()
		main_default_depth_t = actor.sim_depth_t.duplicate()
		var main_fb := ["pelvis", "spine_01", "thigh_l", "thigh_r", "skirt_back_cloth_01", "skirt_cloth_l_01", "skirt_front_cloth_01"]
		var m_rb := _build_mesh_root_bone_options(actor.bone_names, actor.bone_rest, actor.sim_bones, actor.sim_weights, actor.sim_default_alpha, Paragon.FIXED_ALPHA_THRESHOLD, main_fb if id == "sparrow_default" else [])
		main_available_root_bones = m_rb.available
		main_default_root_bones = m_rb.defaults
		main_root_bones = (m_rb.defaults as Array).duplicate()
		if not actor.strap_chains.is_empty():
			var s_chains: Array = []
			for ch in actor.strap_chains:
				s_chains.append(ch.ids)
			var s_rb := _build_chain_root_bone_options(actor.bone_names, actor.bone_rest, s_chains)
			straps_available_root_bones = s_rb.available
			straps_default_root_bones = s_rb.defaults
			straps_root_bones = (s_rb.defaults as Array).duplicate()
	return true

func _main_part_label() -> String:
	match character_id:
		"sparrow_rogue": return "망토"
		"sparrow_default": return "스커트"
		"countess_shogun": return "허리천"
		"countess_default": return "헤어"
		"gideon_default": return "하의천"
	return "메인"

func _straps_part_label() -> String:
	return "포니테일" if character_id == "sparrow_default" else "스트랩"

func set_patch_contact(local_contact: bool, swept_contact: bool = false) -> bool:
	if not local_contact and not swept_contact:
		_patch_contact = null
		return true
	if not waist and not countess_hair:
		return false
	if _patch_contact and _patch_contact.local_enabled == local_contact and _patch_contact.sweep_enabled == swept_contact:
		return true
	_patch_contact = PatchContact.new(local_contact, swept_contact)
	return true

func _patch_contact_active() -> bool:
	return main_enabled and main_enable_collision and main_collision_active >= 0.5 and bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled))

func get_tuning_defaults() -> Dictionary:
	if model is Paragon:
		var defaults: Dictionary = model.default_settings
		return {"local_patch_contact":false, "swept_patch_contact":false,
			"stiffness":defaults.standardStiffness, "lateral_stiffness":1.0, "shear_stiffness":1.0, "stretch_limit":1.0, "compression_limit":1.0, "standard_use_substep":false,
			"stretch_stiffness":defaults.stretchStiffness, "allowed_stretch":float(defaults.get("allowedStretch", 0.04)), "stretch_rigid_factor":0.0, "stretch_use_substep":false,
			"bend_stiffness":defaults.bendStiffness, "bend_curvature":1.0, "bend_flatness":0.0, "bend_max_angle_deg":180.0, "bend_use_substep":false,
			"stitch_stiffness":0.0, "allowed_stitch_distance":0.05, "stitch_use_substep":false,
			"damping":defaults.damping, "particle_friction":defaults.particleFriction,
			"particle_radius":float(defaults.get("particleRadius", 1.0)),
			"world_damp_loc":float(defaults.get("worldDampingLocation", 0.0)),
			"world_damp_rot":float(defaults.get("worldDampingRotation", 0.0)),
			"local_range_stiffness":float(defaults.get("stiffness", 0.0)), "local_range_max_cm":-1.0,
			"use_min_normal_dist":false, "min_normal_dist":-0.04,
			"use_max_normal_dist":false, "max_normal_dist":0.25, "normal_stiffness":1.0,
			"pin_mode":0, "fixed_vertex_alpha":int(defaults.get("fixedVertexAlpha", 10)), "top_pin_band":0.10, "particle_mass":float(defaults.get("particleMass", 15.0)),
			"double_sided":bool(defaults.get("doubleSided", true)), "dummy_bone_length":0.0, "limit_angle":180.0,
			"use_mesh_topology":true, "use_substep_collidable":true, "use_fixed_timestep":bool(defaults.get("useFixedTimeStep", true)),
			"target_framerate":float(defaults.get("targetFramerate", 60.0)), "teleport_velocity":float(defaults.get("teleportVelocity", 1500.0)), "reset_after_teleport":bool(defaults.get("resetAfterTeleport", true)),
			"use_blend_translation":false, "min_translation_blend":0.0, "max_translation_blend":1.0, "simulation_method":int(defaults.get("simulationMethod", 0)),
			"iterations":3, "substeps":1, "slow_motion_factor":1.0,
			"gravity_scale":1.0, "travel_scale":1.0, "local_range_scale":1.0, "radius_scale":1.0, "wind_scale":1.0, "enabled":true,
			"enable_standard":true, "enable_stretch":true, "enable_bend":true, "enable_stitch":false, "enable_local_range":true, "enable_collision":true, "collision_active":1.0}
	if model is Ten and not ten_parts.is_empty():
		var p0: Dictionary = ten_parts[0]
		return {"stiffness":float(p0.stiffness), "lateral_stiffness":float(p0.lateral_stiffness), "shear_stiffness":float(p0.get("shear_stiffness", 1.0)), "stretch_limit":float(p0.get("stretch_limit", 1.0)), "compression_limit":float(p0.get("compression_limit", 1.0)), "standard_use_substep":bool(p0.get("standard_use_substep", false)),
			"stretch_stiffness":float(p0.stretch_stiffness), "allowed_stretch":float(p0.allowed_stretch), "stretch_rigid_factor":float(p0.get("stretch_rigid_factor", 0.0)), "stretch_use_substep":bool(p0.get("stretch_use_substep", false)),
			"bend_stiffness":float(p0.bend_stiffness), "bend_curvature":float(p0.get("bend_curvature", 1.0)), "bend_flatness":float(p0.get("bend_flatness", 0.0)), "bend_max_angle_deg":float(p0.get("bend_max_angle_deg", 180.0)), "bend_use_substep":bool(p0.get("bend_use_substep", false)),
			"stitch_stiffness":float(p0.get("stitch_stiffness", 0.0)), "allowed_stitch_distance":float(p0.get("allowed_stitch_distance", 0.05)), "stitch_use_substep":bool(p0.get("stitch_use_substep", false)),
			"damping":float(p0.damping), "particle_friction":float(p0.particle_friction),
			"particle_radius":float(p0.particle_radius),
			"world_damp_loc":float(p0.world_damp_loc),
			"world_damp_rot":float(p0.world_damp_rot),
			"local_range_stiffness":float(p0.local_range_stiffness), "local_range_max_cm":float(p0.get("local_range_max_cm", -1.0)),
			"use_min_normal_dist":false, "min_normal_dist":-0.04,
			"use_max_normal_dist":false, "max_normal_dist":0.25, "normal_stiffness":1.0,
			"pin_mode":int(p0.get("pin_mode", 0)), "fixed_vertex_alpha":int(p0.get("fixed_vertex_alpha", 10)), "top_pin_band":float(p0.get("top_pin_band", 0.10)), "particle_mass":float(p0.get("particle_mass", 15.0)),
			"double_sided":bool(p0.get("double_sided", true)), "dummy_bone_length":float(p0.get("dummy_bone_length", 0.0)), "limit_angle":float(p0.get("limit_angle", 180.0)),
			"use_mesh_topology":bool(p0.get("use_mesh_topology", true)), "use_substep_collidable":bool(p0.get("use_substep_collidable", true)), "use_fixed_timestep":bool(p0.get("use_fixed_timestep", true)),
			"target_framerate":float(p0.get("target_framerate", 60.0)), "teleport_velocity":float(p0.get("teleport_velocity", 1500.0)), "reset_after_teleport":bool(p0.get("reset_after_teleport", true)),
			"use_blend_translation":bool(p0.get("use_blend_translation", false)), "min_translation_blend":float(p0.get("min_translation_blend", 0.0)), "max_translation_blend":float(p0.get("max_translation_blend", 1.0)), "simulation_method":int(p0.get("simulation_method", 0)),
			"iterations":3, "substeps":int(p0.substeps), "slow_motion_factor":float(p0.get("slow_motion_factor", 1.0)),
			"gravity_scale":1.0, "travel_scale":1.0, "local_range_scale":1.0, "radius_scale":1.0, "wind_scale":1.0, "enabled":true,
			"enable_standard":true, "enable_stretch":true, "enable_bend":true, "enable_stitch":false, "enable_local_range":true, "enable_collision":true, "collision_active":1.0}
	return {}

func get_active_shapes() -> Array:
	if model is Paragon:
		return model.active_shapes
	if model is Ten:
		return ten_active_shapes
	return []

# 솔리드 충돌체 뷰모드용 형상 목록을 반환한다.
func get_debug_collider_shapes() -> Array:
	return get_active_shapes()

# 단일 파티클이 캡슐/구체/바닥 충돌체와 접촉 중(dist <= r + pr_m + contact_eps)인지 판정하고 법선을 반환한다.
static func _classify_point_contact(p: Vector3, pr_m: float, shapes: Array, check_ground: bool, ground_y: float, contact_eps := 0.006) -> Dictionary:
	var best_sd := INF
	var best_n := Vector3.UP
	var hit := false
	for sh in shapes:
		if not sh is Array or (sh as Array).size() < 4:
			continue
		var ra := float(sh[2])
		var rb := float(sh[3])
		if ra <= 0.0 or rb <= 0.0 or ra > 2.0 or rb > 2.0:
			continue
		var a: Vector3 = sh[0]
		var b: Vector3 = sh[1]
		var ab := b - a
		var ab2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
		var c := a + ab * t
		var r := ra + (rb - ra) * t
		var diff := p - c
		var dist := diff.length()
		var sd := dist - (r + pr_m)
		if sd < best_sd:
			best_sd = sd
			best_n = (diff / dist) if dist > 1e-6 else Vector3.UP
			if sd <= contact_eps:
				hit = true
	if check_ground:
		var sd_g := p.y - (ground_y + pr_m)
		if sd_g < best_sd:
			best_sd = sd_g
			best_n = Vector3.UP
		if sd_g <= contact_eps:
			hit = true
	return {"hit": hit, "normal": best_n}

# 충돌체 뷰모드용 3상태 시뮬레이션 파티클(비활성 / 활성·비접촉 / 충돌 중) 버퍼를 수집한다.
func get_collider_debug_particles(sim_points: PackedVector3Array) -> Dictionary:
	var dis_pos := PackedVector3Array()
	var act_pos := PackedVector3Array()
	var hit_pos := PackedVector3Array()
	var hit_nrm := PackedVector3Array()
	var debug_shapes := get_debug_collider_shapes()
	var gy := get_ground_plane_local_y()
	var chk_g := ground_plane_enabled

	if model is Paragon:
		var actor := model as Paragon
		# 1) 메인 천(허리천/망토/스커트 등) 이동 가능 입자 분류.
		if not sim_points.is_empty() and sim_points.size() == actor.sim_alpha.size():
			var main_cm := get_heatmap_values("collision")
			var main_pr := clampf(float(actor.sim_settings.get("particleRadius", 1.0)) * 0.01, 0.0, 0.05)
			for i in sim_points.size():
				if actor.sim_alpha[i] <= Paragon.FIXED_ALPHA_THRESHOLD:
					continue
				var col_on := (i >= main_cm.size()) or (main_cm[i] >= 0.5)
				var p := sim_points[i]
				if not col_on:
					dis_pos.append(p)
				else:
					var ct := _classify_point_contact(p, main_pr, debug_shapes, chk_g, gy)
					if bool(ct.hit):
						hit_pos.append(p)
						hit_nrm.append(ct.normal as Vector3)
					else:
						act_pos.append(p)

		# 2) 쇼군 갑옷/로인클로스/어깨장식/헤어 패널 입자 분류.
		if armor != null:
			for panel in armor.panels:
				var gt: Dictionary = armor.group_tuning.get(panel.kind, Panels.default_group_params(str(panel.kind)))
				if not bool(gt.get("enabled", true)):
					continue
				var pts: PackedVector3Array = panel.get("points", PackedVector3Array())
				var mask: PackedFloat32Array = panel.get("mask", PackedFloat32Array())
				var cm: PackedFloat32Array = panel.get("collision_mask", PackedFloat32Array())
				var p_shapes := debug_shapes
				var pr_m := clampf(float(gt.get("particle_radius", 0.7)) * 0.01, 0.0, 0.05)
				for i in mini(pts.size(), mask.size()):
					if mask[i] <= 0.04:
						continue
					var col_on := (i >= cm.size()) or (cm[i] >= 0.5)
					var p := pts[i]
					if not col_on:
						dis_pos.append(p)
					else:
						var ct := _classify_point_contact(p, pr_m, p_shapes, chk_g, gy)
						if bool(ct.hit):
							hit_pos.append(p)
							hit_nrm.append(ct.normal as Vector3)
						else:
							act_pos.append(p)

		# 3) 스트랩/포니테일 체인 입자 분류.
		var s_cv: Dictionary = straps_spring_curves.get("collision_curve", Panels.DEFAULT_SPRING_CURVE)
		for ch in actor.strap_chains:
			var pts_s: PackedVector3Array = ch.get("local_points", ch.cloth.points)
			var tr_s: PackedFloat32Array = ch.cloth.settings.travelCm
			var rows_s := pts_s.size() / 3
			var pr_s := clampf(float(ch.cloth.settings.get("particleRadius", 1.0)) * 0.01, 0.0, 0.05)
			if rows_s < 2 or pts_s.size() != rows_s * 3:
				continue
			for r in rows_s:
				var t_s := float(r) / float(maxi(rows_s - 1, 1))
				var col_on := straps_enable_collision and (eval_spring_curve(t_s, s_cv) * straps_collision_active >= 0.5)
				for lane in 3:
					var idx := r * 3 + lane
					if idx >= tr_s.size() or tr_s[idx] <= 0.0:
						continue
					var p := pts_s[idx]
					if not col_on:
						dis_pos.append(p)
					else:
						var ct := _classify_point_contact(p, pr_s, debug_shapes, chk_g, gy)
						if bool(ct.hit):
							hit_pos.append(p)
							hit_nrm.append(ct.normal as Vector3)
						else:
							act_pos.append(p)
	elif model is Ten:
		var all_on := bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled))
		var cm_ten := get_heatmap_values("collision")
		var n_ten := mini(sim_points.size(), ten_sim_alpha.size())
		for i in n_ten:
			if ten_sim_alpha[i] <= 0.01:
				continue
			var pi := ten_sim_part_idx[i] if i < ten_sim_part_idx.size() else 0
			var tp: Dictionary = ten_parts[pi] if (pi >= 0 and pi < ten_parts.size()) else {}
			if not all_on or not bool(tp.get("enabled", true)):
				continue
			var col_on := (i >= cm_ten.size()) or (cm_ten[i] >= 0.5)
			var p := sim_points[i]
			if not col_on:
				dis_pos.append(p)
			else:
				var pr_t := clampf(float(tp.get("particle_radius", 1.0)) * 0.01, 0.0, 0.05)
				var ct := _classify_point_contact(p, pr_t, ten_active_shapes, chk_g, gy)
				if bool(ct.hit):
					hit_pos.append(p)
					hit_nrm.append(ct.normal as Vector3)
				else:
					act_pos.append(p)

	return {
		"disabled_pos": dis_pos,
		"active_pos": act_pos,
		"colliding_pos": hit_pos,
		"colliding_nrm": hit_nrm,
		"disabled_count": dis_pos.size(),
		"active_count": act_pos.size(),
		"colliding_count": hit_pos.size(),
	}

func get_debug_panels() -> Array:
	if model is Paragon:
		var out: Array = []
		if armor:
			out.append_array(armor.panels)
		for ch in model.strap_chains:
			var pts_v: Variant = ch.get("local_points", null)
			if pts_v is PackedVector3Array and (pts_v as PackedVector3Array).size() >= 6:
				out.append({
					"kind": "tassel",
					"points": pts_v,
					"mask": ch.get("alpha", PackedFloat32Array()),
					"skip_solid": true,
				})
		return out
	if model is Ten:
		return ten_debug_panels
	return []

func get_sim_alpha() -> PackedFloat32Array:
	if model is Paragon:
		return model.sim_alpha
	if model is Ten:
		return ten_sim_alpha
	return PackedFloat32Array()

func get_sim_triangles() -> PackedInt32Array:
	if model is Paragon and not model.has_cloth_render:
		return PackedInt32Array()
	return _sim_triangles

func get_dynamic_is_full_sim_mesh() -> Array[bool]:
	var out: Array[bool] = []
	if model is Paragon:
		out.append(bool(model.has_cloth_render))
	elif model is Ten:
		for part in model.parts:
			out.append(not part.has("ribbons"))
	return out

func get_heatmap_values(mode: String, custom_curve: Dictionary = {}) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if mode == "" or mode == "alpha":
		var al := get_sim_alpha()
		out.resize(al.size())
		for i in al.size():
			out[i] = 1.0 - clampf(al[i], 0.0, 1.0)
		return out
	var ckey := mode + "_curve"
	if mode == "collision":
		# 충돌 활성 그래프 히트맵: 1.0(활성=시안), 0.0(비활성=적색).
		if model is Paragon:
			return _eval_collision_mask(model.sim_depth_t, model.sim_alpha, main_enable_collision, main_collision_active, main_spring_curves.get("collision_curve", Panels.DEFAULT_SPRING_CURVE))
		if model is Ten:
			var nc := ten_sim_depth_t.size()
			out.resize(nc)
			for i in nc:
				var pi_c := ten_sim_part_idx[i] if i < ten_sim_part_idx.size() else 0
				var tp_c: Dictionary = ten_parts[pi_c] if (pi_c >= 0 and pi_c < ten_parts.size()) else {}
				var en_c := bool(tp_c.get("enable_collision", true))
				var act_c := float(tp_c.get("collision_active", 1.0))
				var cv_c: Dictionary = tp_c.get("collision_curve", Panels.DEFAULT_SPRING_CURVE)
				var al_ok := i >= ten_sim_alpha.size() or ten_sim_alpha[i] > 0.01
				out[i] = 1.0 if (en_c and al_ok and eval_spring_curve(ten_sim_depth_t[i], cv_c) * act_c >= 0.5) else 0.0
			return out
	if model is Paragon:
		var dt_arr: PackedFloat32Array = model.sim_depth_t
		out.resize(dt_arr.size())
		var cv: Dictionary = custom_curve if (mode == "custom" and not custom_curve.is_empty()) else main_spring_curves.get(ckey, Panels.DEFAULT_SPRING_CURVE)
		for i in dt_arr.size():
			out[i] = eval_spring_curve(dt_arr[i], cv)
		return out
	if model is Ten:
		var n := ten_sim_depth_t.size()
		out.resize(n)
		for i in n:
			var pi := ten_sim_part_idx[i] if i < ten_sim_part_idx.size() else 0
			var cv: Dictionary = custom_curve if (mode == "custom" and not custom_curve.is_empty()) else (ten_parts[pi].get(ckey, Panels.DEFAULT_SPRING_CURVE) if pi >= 0 and pi < ten_parts.size() else Panels.DEFAULT_SPRING_CURVE)
			out[i] = eval_spring_curve(ten_sim_depth_t[i], cv)
		return out
	return out

func get_debug_panels_for_heatmap(mode: String, custom_curve: Dictionary, active: bool) -> Array:
	var base := get_debug_panels()
	if not active or mode == "" or mode == "alpha" or base.is_empty():
		return base
	var ckey := mode + "_curve"
	var out: Array = []
	for pv in base:
		if not pv is Dictionary:
			out.append(pv)
			continue
		var p: Dictionary = (pv as Dictionary).duplicate()
		var pts_v: Variant = p.get("points", PackedVector3Array())
		if pts_v is PackedVector3Array:
			var pts: PackedVector3Array = pts_v
			var rows := pts.size() / 3
			if rows >= 2 and pts.size() == rows * 3:
				var cv: Dictionary = Panels.DEFAULT_SPRING_CURVE
				if mode == "custom" and not custom_curve.is_empty():
					cv = custom_curve
				elif model is Paragon and armor and p.has("kind") and armor.group_tuning.has(p.kind):
					cv = (armor.group_tuning[p.kind] as Dictionary).get(ckey, Panels.DEFAULT_SPRING_CURVE)
				elif model is Ten and not ten_parts.is_empty():
					var tp_idx := int(p.get("part_idx", 0))
					if tp_idx >= 0 and tp_idx < ten_parts.size():
						cv = (ten_parts[tp_idx] as Dictionary).get(ckey, Panels.DEFAULT_SPRING_CURVE)
				var heat := PackedFloat32Array()
				heat.resize(pts.size())
				if mode == "collision" and p.has("collision_mask") and (p.collision_mask as PackedFloat32Array).size() == pts.size():
					# 쇼군 갑옷/로인클로스 패널은 실제 솔버에 주입된 collision_mask를 그대로 시각화한다.
					heat = (p.collision_mask as PackedFloat32Array).duplicate()
				elif mode == "collision":
					var en_cm := true
					var act_cm := 1.0
					if model is Paragon and armor and p.has("kind") and armor.group_tuning.has(p.kind):
						var gt_cm: Dictionary = armor.group_tuning[p.kind]
						en_cm = bool(gt_cm.get("enable_collision", true))
						act_cm = float(gt_cm.get("collision_active", 1.0))
					elif model is Ten and not ten_parts.is_empty():
						var tp_cm := int(p.get("part_idx", 0))
						if tp_cm >= 0 and tp_cm < ten_parts.size():
							en_cm = bool(ten_parts[tp_cm].get("enable_collision", true))
							act_cm = float(ten_parts[tp_cm].get("collision_active", 1.0))
					for r in rows:
						var hv_c := 1.0 if (en_cm and eval_spring_curve(float(r) / float(maxi(rows - 1, 1)), cv) * act_cm >= 0.5) else 0.0
						heat[r * 3] = hv_c
						heat[r * 3 + 1] = hv_c
						heat[r * 3 + 2] = hv_c
				else:
					for r in rows:
						var hv := eval_spring_curve(float(r) / float(maxi(rows - 1, 1)), cv)
						heat[r * 3] = hv
						heat[r * 3 + 1] = hv
						heat[r * 3 + 2] = hv
				p["heat"] = heat
		out.append(p)
	if model is Paragon and not model.strap_chains.is_empty():
		var ckey_s := mode + "_curve"
		var strap_cv: Dictionary = custom_curve if (mode == "custom" and not custom_curve.is_empty()) else straps_spring_curves.get(ckey_s, Panels.DEFAULT_SPRING_CURVE)
		for ch in model.strap_chains:
			var pts_s: PackedVector3Array = ch.get("local_points", ch.cloth.points)
			var rows_s := pts_s.size() / 3
			if rows_s < 2 or pts_s.size() != rows_s * 3:
				continue
			var tr_s: PackedFloat32Array = ch.cloth.settings.travelCm
			var mask_s := PackedFloat32Array()
			mask_s.resize(pts_s.size())
			for vi in pts_s.size():
				mask_s[vi] = 1.0 if (vi < tr_s.size() and tr_s[vi] > 0.0) else 0.0
			var sp := {"kind": "straps", "points": pts_s, "mask": mask_s}
			if mode != "" and mode != "alpha":
				var heat_s := PackedFloat32Array()
				heat_s.resize(pts_s.size())
				for r in rows_s:
					var t_s := float(r) / float(maxi(rows_s - 1, 1))
					var hv_s := (1.0 if (straps_enable_collision and eval_spring_curve(t_s, strap_cv) * straps_collision_active >= 0.5) else 0.0) if mode == "collision" else eval_spring_curve(t_s, strap_cv)
					heat_s[r * 3] = hv_s
					heat_s[r * 3 + 1] = hv_s
					heat_s[r * 3 + 2] = hv_s
				sp["heat"] = heat_s
			out.append(sp)
	return out

func get_parts_meta() -> Array:
	var out: Array = [{"id": "all", "label": "전체"}]
	if model is Ten:
		for tp in ten_parts:
			out.append({"id": str(tp.id), "label": str(tp.label)})
		return out
	if not model is Paragon:
		return out
	var actor := model as Paragon
	out.append({"id": "main", "label": _main_part_label()})
	if not actor.strap_chains.is_empty():
		out.append({"id": "straps", "label": _straps_part_label()})
	if armor:
		out.append({"id": "armor", "label": "갑옷"})
		out.append({"id": "tassel", "label": "어깨장식"})
		out.append({"id": "hair", "label": "헤어"})
	return out

func get_parts_telemetry() -> Dictionary:
	var out := {}
	if model is Ten:
		var all_on := bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled))
		for i in ten_parts.size():
			var tp: Dictionary = ten_parts[i]
			var part: Dictionary = model.parts[i]
			var locked := 0
			var active := 0
			var p_cnt := 0
			var b_cnt := 0
			var strands := 1
			var rows := 8
			if part.has("ribbons"):
				strands = part.ribbons.size()
				rows = 0
				for r_i in part.ribbons.size():
					var rib = part.ribbons[r_i]
					p_cnt += rib.rest.size()
					b_cnt += rib.ids.size()
					rows = maxi(rows, rib.centers.size())
					var ra: PackedFloat32Array = tp.ribbon_alphas[r_i]
					for av in ra:
						if av <= 0.01:
							locked += 1
						else:
							active += 1
			else:
				var al: PackedFloat32Array = part.proxy.alpha if part.has("proxy") else part.alpha
				p_cnt = al.size()
				b_cnt = int(tp.get("planted_bone_count", 0))
				for av in al:
					if av <= 0.01:
						locked += 1
					else:
						active += 1
			out[str(tp.id)] = {
				"label": str(tp.label),
				"enabled": all_on and bool(tp.enabled),
				"enable_standard": bool(tp.enable_standard),
				"enable_stretch": bool(tp.enable_stretch),
				"enable_bend": bool(tp.enable_bend),
				"enable_stitch": bool(tp.get("enable_stitch", false)),
				"enable_local_range": bool(tp.enable_local_range),
				"enable_collision": bool(tp.get("enable_collision", true)),
				"collision_active": float(tp.get("collision_active", 1.0)),
				"stiffness": float(tp.stiffness),
				"lateral_stiffness": float(tp.lateral_stiffness),
				"shear_stiffness": float(tp.get("shear_stiffness", 1.0)),
				"stretch_limit": float(tp.get("stretch_limit", 1.0)),
				"compression_limit": float(tp.get("compression_limit", 1.0)),
				"standard_use_substep": bool(tp.get("standard_use_substep", false)),
				"bend_stiffness": float(tp.bend_stiffness),
				"bend_curvature": float(tp.get("bend_curvature", 1.0)),
				"bend_flatness": float(tp.get("bend_flatness", 0.0)),
				"bend_max_angle_deg": float(tp.get("bend_max_angle_deg", 180.0)),
				"bend_use_substep": bool(tp.get("bend_use_substep", false)),
				"stretch_stiffness": float(tp.stretch_stiffness),
				"allowed_stretch": float(tp.allowed_stretch),
				"stretch_rigid_factor": float(tp.get("stretch_rigid_factor", 0.0)),
				"stretch_use_substep": bool(tp.get("stretch_use_substep", false)),
				"stitch_stiffness": float(tp.get("stitch_stiffness", 0.0)),
				"allowed_stitch_distance": float(tp.get("allowed_stitch_distance", 0.05)),
				"stitch_use_substep": bool(tp.get("stitch_use_substep", false)),
				"damping": float(tp.damping),
				"local_range_scale": float(tp.local_range_scale),
				"local_range_max_cm": float(tp.get("local_range_max_cm", -1.0)),
				"local_range_stiffness": float(tp.local_range_stiffness),
				"use_min_normal_dist": bool(tp.use_min_normal_dist),
				"min_normal_dist": float(tp.min_normal_dist),
				"use_max_normal_dist": bool(tp.use_max_normal_dist),
				"max_normal_dist": float(tp.max_normal_dist),
				"normal_stiffness": float(tp.normal_stiffness),
				"pin_mode": int(tp.get("pin_mode", 0)),
				"fixed_vertex_alpha": int(tp.get("fixed_vertex_alpha", 10)),
				"top_pin_band": float(tp.get("top_pin_band", 0.10)),
				"particle_mass": float(tp.get("particle_mass", 15.0)),
				"double_sided": bool(tp.get("double_sided", true)),
				"dummy_bone_length": float(tp.get("dummy_bone_length", 0.0)),
				"limit_angle": float(tp.get("limit_angle", 180.0)),
				"use_mesh_topology": bool(tp.get("use_mesh_topology", true)),
				"use_substep_collidable": bool(tp.get("use_substep_collidable", true)),
				"use_fixed_timestep": bool(tp.get("use_fixed_timestep", true)),
				"target_framerate": float(tp.get("target_framerate", 60.0)),
				"teleport_velocity": float(tp.get("teleport_velocity", 1500.0)),
				"reset_after_teleport": bool(tp.get("reset_after_teleport", true)),
				"use_blend_translation": bool(tp.get("use_blend_translation", false)),
				"min_translation_blend": float(tp.get("min_translation_blend", 0.0)),
				"max_translation_blend": float(tp.get("max_translation_blend", 1.0)),
				"simulation_method": int(tp.get("simulation_method", 0)),
				"iterations": int(tp.iterations),
				"substeps": int(tp.substeps),
				"slow_motion_factor": float(tp.get("slow_motion_factor", 1.0)),
				"particle_friction": float(tp.particle_friction),
				"particle_radius": float(tp.particle_radius),
				"world_damp_loc": float(tp.world_damp_loc),
				"world_damp_rot": float(tp.world_damp_rot),
				"gravity_scale": float(tp.gravity_scale),
				"wind_scale": float(tp.wind_scale),
				"use_alpha_curve": bool(tp.use_alpha_curve),
				"alpha_curve": (tp.alpha_curve as Dictionary).duplicate(true),
				"standard_curve": (tp.standard_curve as Dictionary).duplicate(true),
				"stretch_curve": (tp.stretch_curve as Dictionary).duplicate(true),
				"bend_curve": (tp.bend_curve as Dictionary).duplicate(true),
				"stitch_curve": (tp.get("stitch_curve", Panels.DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
				"local_range_curve": (tp.local_range_curve as Dictionary).duplicate(true),
				"collision_curve": (tp.get("collision_curve", Panels.DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
				"particles": p_cnt,
				"bones": b_cnt,
				"strands": strands,
				"rows": rows,
				"locked_count": locked,
				"active_count": active,
				"root_bones": (tp.root_bones as Array).duplicate(),
				"available_root_bones": (tp.available_root_bones as Array).duplicate(true),
			}
		return out
	if not model is Paragon:
		return out
	var actor := model as Paragon
	var locked := 0
	var active := 0
	for a in actor.sim_alpha:
		if a <= Paragon.FIXED_ALPHA_THRESHOLD:
			locked += 1
		else:
			active += 1
	var cfg: Dictionary = actor.sim_settings
	out["main"] = {
		"label": _main_part_label(),
		"enabled": bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)) and main_enabled,
		"enable_standard": main_enable_standard,
		"enable_stretch": main_enable_stretch,
		"enable_bend": main_enable_bend,
		"enable_local_range": main_enable_local_range,
		"enable_collision": main_enable_collision,
		"collision_active": main_collision_active,
		"stiffness": float(cfg.get("standardStiffness", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.standardStiffness)),
		"lateral_stiffness": main_lateral_stiffness,
		"bend_stiffness": float(cfg.get("bendStiffness", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.bendStiffness)),
		"stretch_stiffness": float(cfg.get("stretchStiffness", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.stretchStiffness)),
		"allowed_stretch": float(cfg.get("allowedStretch", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.allowedStretch)),
		"damping": float(cfg.get("damping", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.damping)),
		"local_range_scale": float(_tuning.get("local_range_scale", _tuning.get("travel_scale", 1.0))),
		"local_range_stiffness": float(cfg.get("stiffness", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.stiffness)),
		"use_min_normal_dist": main_use_min_nd,
		"min_normal_dist": main_min_nd,
		"use_max_normal_dist": main_use_max_nd,
		"max_normal_dist": main_max_nd,
		"normal_stiffness": main_normal_stiffness,
		"iterations": main_iterations,
		"substeps": main_substeps,
		"slow_motion_factor": main_slow_motion_factor,
		"particle_friction": float(cfg.get("particleFriction", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.particleFriction)),
		"particle_radius": float(cfg.get("particleRadius", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.particleRadius)),
		"world_damp_loc": float(cfg.get("worldDampingLocation", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.worldDampingLocation)),
		"world_damp_rot": float(cfg.get("worldDampingRotation", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.worldDampingRotation)),
		"gravity_scale": gravity_scale,
		"wind_scale": main_wind_scale,
		"use_alpha_curve": main_use_curve,
		"alpha_curve": main_curve.duplicate(true),
		"standard_curve": (main_spring_curves.standard_curve as Dictionary).duplicate(true),
		"stretch_curve": (main_spring_curves.stretch_curve as Dictionary).duplicate(true),
		"bend_curve": (main_spring_curves.bend_curve as Dictionary).duplicate(true),
		"local_range_curve": (main_spring_curves.local_range_curve as Dictionary).duplicate(true),
		"collision_curve": (main_spring_curves.collision_curve as Dictionary).duplicate(true),
		"particles": actor.sim_rest.size(),
		"bones": bone_count if waist == null else Waist.ISLANDS * Waist.BONES_PER_ISLAND,
		"strands": 1,
		"rows": 8,
		"locked_count": locked,
		"active_count": active,
		"root_bones": main_root_bones.duplicate(),
		"available_root_bones": main_available_root_bones.duplicate(true),
	}
	if not actor.strap_chains.is_empty():
		var sp_cnt := 0
		var sb_cnt := 0
		var s_rows := 0
		var s_lock := 0
		var s_act := 0
		for ch in actor.strap_chains:
			var r_cnt := int(ch.rest.size() / 3)
			sp_cnt += ch.rest.size()
			sb_cnt += (ch.ids as PackedInt32Array).size()
			s_rows = maxi(s_rows, r_cnt)
			var tr: PackedFloat32Array = ch.cloth.settings.travelCm
			for dist in tr:
				if dist <= 0.0:
					s_lock += 1
				else:
					s_act += 1
		out["straps"] = {
			"label": _straps_part_label(),
			"enabled": bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)) and straps_enabled,
			"enable_standard": straps_enable_standard,
			"enable_stretch": straps_enable_stretch,
			"enable_bend": straps_enable_bend,
			"enable_local_range": straps_enable_local_range,
			"enable_collision": straps_enable_collision,
			"collision_active": straps_collision_active,
			"stiffness": float(straps_tuning.get("stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.standardStiffness)),
			"lateral_stiffness": float(straps_tuning.get("lateral_stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.lateral_stiffness)),
			"bend_stiffness": float(straps_tuning.get("bend_stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.bendStiffness)),
			"stretch_stiffness": float(straps_tuning.get("stretch_stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.stretchStiffness)),
			"allowed_stretch": float(straps_tuning.get("allowed_stretch", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.allowedStretch)),
			"damping": float(straps_tuning.get("damping", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.damping)),
			"local_range_scale": float(straps_tuning.get("local_range_scale", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.local_range_scale)),
			"local_range_stiffness": float(straps_tuning.get("local_range_stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.stiffness)),
			"use_min_normal_dist": bool(straps_tuning.get("use_min_normal_dist", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.use_min_normal_dist)),
			"min_normal_dist": float(straps_tuning.get("min_normal_dist", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.min_normal_dist)),
			"use_max_normal_dist": bool(straps_tuning.get("use_max_normal_dist", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.use_max_normal_dist)),
			"max_normal_dist": float(straps_tuning.get("max_normal_dist", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.max_normal_dist)),
			"normal_stiffness": float(straps_tuning.get("normal_stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.normal_stiffness)),
			"iterations": int(straps_tuning.get("iterations", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.iterations)),
			"substeps": int(straps_tuning.get("substeps", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.subSteps)),
			"particle_friction": float(straps_tuning.get("particle_friction", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.particleFriction)),
			"particle_radius": float(straps_tuning.get("particle_radius", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.particleRadius)),
			"world_damp_loc": float(straps_tuning.get("world_damp_loc", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.worldDampingLocation)),
			"world_damp_rot": float(straps_tuning.get("world_damp_rot", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.worldDampingRotation)),
			"gravity_scale": straps_gravity_scale,
			"wind_scale": straps_wind_scale,
			"use_alpha_curve": straps_use_curve,
			"alpha_curve": straps_curve.duplicate(true),
			"standard_curve": (straps_spring_curves.standard_curve as Dictionary).duplicate(true),
			"stretch_curve": (straps_spring_curves.stretch_curve as Dictionary).duplicate(true),
			"bend_curve": (straps_spring_curves.bend_curve as Dictionary).duplicate(true),
			"local_range_curve": (straps_spring_curves.local_range_curve as Dictionary).duplicate(true),
			"collision_curve": (straps_spring_curves.collision_curve as Dictionary).duplicate(true),
			"particles": sp_cnt,
			"bones": sb_cnt,
			"strands": actor.strap_chains.size(),
			"rows": s_rows,
			"locked_count": s_lock,
			"active_count": s_act,
			"root_bones": straps_root_bones.duplicate(),
			"available_root_bones": straps_available_root_bones.duplicate(true),
		}
	if armor:
		var labels := {"armor": "갑옷", "tassel": "어깨장식", "hair": "헤어"}
		for kind in ["armor", "tassel", "hair"]:
			var gt := armor.get_group_telemetry(kind)
			gt["label"] = labels[kind]
			if not bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)):
				gt["enabled"] = false
			out[kind] = gt
	return out

func _compute_main_alpha_travel(actor: Paragon, travel_scale: float) -> Dictionary:
	var base_al: PackedFloat32Array = main_custom_alpha if main_root_bones_custom and main_custom_alpha.size() == actor.sim_default_alpha.size() else actor.sim_default_alpha
	var base_tr: PackedFloat32Array = main_custom_travel if main_root_bones_custom and main_custom_travel.size() == actor.sim_default_travel_cm.size() else actor.sim_default_travel_cm
	var alpha := base_al.duplicate()
	var travel := PackedFloat32Array()
	travel.resize(base_tr.size())
	var movable_count := 0
	var rng_cv: Dictionary = main_spring_curves.get("local_range_curve", Panels.DEFAULT_SPRING_CURVE)
	if not main_use_curve:
		for i in travel.size():
			var raw_lim: float = maxf(actor.sim_raw_max_dist_cm[i], base_tr[i]) if main_root_bones_custom else actor.sim_raw_max_dist_cm[i]
			travel[i] = minf(base_tr[i] * travel_scale, raw_lim)
			if main_enable_local_range and alpha[i] > Paragon.FIXED_ALPHA_THRESHOLD and raw_lim > 0.0:
				travel[i] = maxf(travel[i] * eval_spring_curve(actor.sim_depth_t[i], rng_cv), 0.05)
			if not main_enable_local_range and alpha[i] > Paragon.FIXED_ALPHA_THRESHOLD and raw_lim > 0.0:
				travel[i] = 500.0
			if alpha[i] > Paragon.FIXED_ALPHA_THRESHOLD and travel[i] > 0.0:
				movable_count += 1
	else:
		var fe := clampf(float(main_curve.get("fixed_end", 0.10)), 0.0, 0.92)
		for i in travel.size():
			var raw_d: float = maxf(actor.sim_raw_max_dist_cm[i], base_tr[i]) if main_root_bones_custom else actor.sim_raw_max_dist_cm[i]
			var def_a: float = base_al[i]
			var depth: float = actor.sim_depth_t[i]
			if raw_d <= 0.0 or def_a <= Paragon.FIXED_ALPHA_THRESHOLD or depth <= fe + 0.002:
				alpha[i] = 0.0
				travel[i] = 0.0
			else:
				var mob := clampf(1.0 - eval_alpha_curve(depth, main_curve), 0.0, 1.0)
				if mob <= Paragon.FIXED_ALPHA_THRESHOLD:
					alpha[i] = 0.0
					travel[i] = 0.0
				else:
					alpha[i] = mob
					travel[i] = 500.0 if not main_enable_local_range else maxf(minf(minf(maxf(raw_d, 25.0), 85.0) * (0.15 + 0.85 * mob) * travel_scale, raw_d) * eval_spring_curve(depth, rng_cv), 0.05)
					if travel[i] > 0.0:
						movable_count += 1
	return {"alpha": alpha, "travel": travel, "movable": movable_count}

func _rebuild_straps() -> bool:
	if not model is Paragon:
		return false
	var actor := model as Paragon
	if actor.strap_chains.is_empty():
		return true
	var range_scale := clampf(float(straps_tuning.get("local_range_scale", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.local_range_scale)), 0.2, 3.0)
	var fe := clampf(float(straps_curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var s0: Dictionary = strap_defaults[0].settings
	var ch0_is_hair := "ponytail" in str(actor.strap_chains[0].name)
	var staged: Array = []
	for i in actor.strap_chains.size():
		var ch: Dictionary = actor.strap_chains[i]
		var def: Dictionary = strap_defaults[i]
		var opts: Dictionary = def.settings.duplicate(true)
		var ch_is_hair := "ponytail" in str(ch.name)
		var scale_from_cloth := ch_is_hair and not ch0_is_hair
		var std_mul_s := mean_spring_curve(straps_spring_curves.standard_curve)
		var str_mul_s := mean_spring_curve(straps_spring_curves.stretch_curve)
		var bnd_mul_s := mean_spring_curve(straps_spring_curves.bend_curve)
		var rng_cv_s: Dictionary = straps_spring_curves.local_range_curve
		if scale_from_cloth:
			# Preserve hair-strap light defaults when strap_chains[0] is a heavier cloth strap.
			var _scale_prop := func(okey: String, tkey: String, max_v: float, mul: float) -> float:
				var own_def := float(opts.get(okey, 0.0))
				var b0 := float(s0.get(okey, own_def))
				var tv := float(straps_tuning.get(tkey, b0))
				var out_v := (own_def * (tv / b0) if b0 > 1e-4 else own_def + tv) * mul
				return clampf(out_v, 0.0, max_v)
			opts.standardStiffness = _scale_prop.call("standardStiffness", "stiffness", 1.0, std_mul_s)
			opts.stretchStiffness = _scale_prop.call("stretchStiffness", "stretch_stiffness", 1.0, str_mul_s)
			opts.allowedStretch = _scale_prop.call("allowedStretch", "allowed_stretch", 0.5, 1.0)
			opts.bendStiffness = _scale_prop.call("bendStiffness", "bend_stiffness", 1.0, bnd_mul_s)
			opts.stiffness = _scale_prop.call("stiffness", "local_range_stiffness", 1.0, 1.0)
			opts.damping = _scale_prop.call("damping", "damping", 1.0, 1.0)
			opts.particleFriction = _scale_prop.call("particleFriction", "particle_friction", 1.0, 1.0)
			opts.particleRadius = _scale_prop.call("particleRadius", "particle_radius", 5.0, 1.0)
			opts.worldDampingLocation = _scale_prop.call("worldDampingLocation", "world_damp_loc", 1.0, 1.0)
			opts.worldDampingRotation = _scale_prop.call("worldDampingRotation", "world_damp_rot", 1.0, 1.0)
		else:
			opts.standardStiffness = clampf(float(straps_tuning.get("stiffness", opts.standardStiffness)) * std_mul_s, 0.0, 1.0)
			opts.stretchStiffness = clampf(float(straps_tuning.get("stretch_stiffness", opts.stretchStiffness)) * str_mul_s, 0.0, 1.0)
			opts.allowedStretch = clampf(float(straps_tuning.get("allowed_stretch", opts.get("allowedStretch", 0.04))), 0.0, 0.5)
			opts.bendStiffness = clampf(float(straps_tuning.get("bend_stiffness", opts.bendStiffness)) * bnd_mul_s, 0.0, 1.0)
			opts.stiffness = clampf(float(straps_tuning.get("local_range_stiffness", opts.get("stiffness", 0.016))), 0.0, 1.0)
			opts.damping = clampf(float(straps_tuning.get("damping", opts.damping)), 0.0, 1.0)
			opts.particleFriction = clampf(float(straps_tuning.get("particle_friction", opts.particleFriction)), 0.0, 1.0)
			opts.particleRadius = clampf(float(straps_tuning.get("particle_radius", opts.get("particleRadius", 1.0))), 0.0, 5.0)
			opts.worldDampingLocation = clampf(float(straps_tuning.get("world_damp_loc", opts.get("worldDampingLocation", 0.0))), 0.0, 1.0)
			opts.worldDampingRotation = clampf(float(straps_tuning.get("world_damp_rot", opts.get("worldDampingRotation", 0.0))), 0.0, 1.0)
		opts.enableStandard = straps_enable_standard
		opts.enableStretch = straps_enable_stretch
		opts.enableBend = straps_enable_bend
		var ids_s: PackedInt32Array = ch.ids
		var start_k := 0
		for k in range(maxi(0, ids_s.size() - 1)):
			var bname_s := actor.bone_names[ids_s[k]]
			if straps_root_bones.has(bname_s):
				start_k = k
		var base_tr: PackedFloat32Array = def.travelCm
		var tr := PackedFloat32Array()
		tr.resize(base_tr.size())
		var mask := PackedFloat32Array()
		mask.resize(base_tr.size())
		var rows := maxi(1, int(ch.rest.size() / 3))
		for v in base_tr.size():
			var row := int(v / 3)
			if row <= start_k:
				tr[v] = 0.0
				mask[v] = 0.0
				continue
			var t := float(row - start_k) / maxf(1.0, float(rows - 1 - start_k))
			var base_v := maxf(base_tr[v], 28.0 * t) if start_k > 0 else base_tr[v]
			if not straps_use_curve:
				tr[v] = base_v * range_scale
				mask[v] = 1.0 if tr[v] > 0.0 else 0.0
			elif t <= fe + 0.002:
				tr[v] = 0.0
				mask[v] = 0.0
			else:
				var mob := clampf(1.0 - eval_alpha_curve(t, straps_curve), 0.0, 1.0)
				if mob <= 0.04:
					tr[v] = 0.0
					mask[v] = 0.0
				else:
					tr[v] = base_v * range_scale * (0.15 + 0.85 * mob)
					mask[v] = mob
			if straps_enable_local_range and mask[v] > 0.0:
				tr[v] = maxf(tr[v] * eval_spring_curve(t, rng_cv_s), 0.05)
			if not straps_enable_local_range and mask[v] > 0.0:
				tr[v] = 500.0
		var def_mask: PackedFloat32Array = def.settings.get("distanceMask", PackedFloat32Array())
		if straps_enable_local_range and def_mask.size() == mask.size():
			var dm_out := PackedFloat32Array()
			dm_out.resize(mask.size())
			for v in mask.size():
				dm_out[v] = float(def_mask[v]) * mask[v]
			opts.distanceMask = dm_out
		elif not straps_enable_local_range:
			var dm_zero := PackedFloat32Array()
			dm_zero.resize(mask.size())
			opts.distanceMask = dm_zero
		opts.travelCm = tr
		opts.subSteps = 1
		# 스트랩 입자별 충돌 활성 마스크(collisionMask) 주입.
		var col_cv_s: Dictionary = straps_spring_curves.get("collision_curve", Panels.DEFAULT_SPRING_CURVE)
		var col_mask_s := PackedFloat32Array()
		col_mask_s.resize(mask.size())
		for v in mask.size():
			var row_c := int(v / 3)
			var t_c := float(maxi(row_c - start_k, 0)) / maxf(1.0, float(rows - 1 - start_k))
			col_mask_s[v] = 1.0 if (straps_enable_collision and mask[v] > 0.04 and eval_spring_curve(t_c, col_cv_s) * straps_collision_active >= 0.5) else 0.0
		opts.collisionMask = col_mask_s
		opts.packedConstraints = true
		var rail := Ten.Cloth.new()
		if not rail.configure(ch.rest, ch.cloth.triangles, mask, opts):
			return false
		rail.acceleration = _gravity[i + 1] * straps_gravity_scale
		staged.append(rail)
	for i in staged.size():
		actor.strap_chains[i].cloth = staged[i]
	return true

func _build_ten_mesh_profile(verts: PackedVector3Array, indices: PackedInt32Array, alpha: PackedFloat32Array, travel_cm: PackedFloat32Array, depth_t: PackedFloat32Array, opts: Dictionary, std_cv: Dictionary, str_cv: Dictionary, bnd_cv: Dictionary, lat_k := 1.0) -> Dictionary:
	var count := verts.size()
	var links := PackedFloat32Array()
	var quads := PackedFloat32Array()
	var tethers := PackedFloat32Array()
	var neighbours: Array[Array] = []
	var movable := PackedInt32Array()
	movable.resize(count)
	var fixed_alpha := float(opts.get("fixedVertexAlpha", 10.0)) / 255.0
	for i in count:
		neighbours.append([])
		movable[i] = 1 if (alpha[i] > fixed_alpha and travel_cm[i] > 0.0) else 0
	var mass := clampf(float(opts.get("particleMass", 15.0)), 0.001, 10000.0)
	var std_k := float(opts.standardStiffness) if bool(opts.enableStandard) else 0.0
	var s_lim := clampf(float(opts.get("stretchLimit", 1.0)), 0.5, 2.0)
	var c_lim := clampf(float(opts.get("compressionLimit", 1.0)), 0.5, 1.0)
	std_k = clampf(std_k * 0.5 * (s_lim + c_lim), 0.0, 1.5)
	var str_k := float(opts.stretchStiffness) if bool(opts.enableStretch) else 0.0
	var str_rigid := clampf(float(opts.get("stretchRigidFactor", 0.0)), 0.0, 1.0)
	str_k = clampf(lerpf(str_k, 1.0, str_rigid), 0.0, 1.0)
	var bnd_k := float(opts.bendStiffness) if bool(opts.enableBend) else 0.0
	var b_curv := clampf(float(opts.get("bendCurvature", 1.0)), 0.0, 2.0)
	var b_flat := clampf(float(opts.get("bendFlatness", 0.0)), 0.0, 1.0)
	var shear_k := clampf(float(opts.get("shearStiffness", 1.0)), 0.0, 1.0)
	var allowed := clampf(float(opts.get("allowedStretch", 0.04)), 0.0, 0.5)
	var use_topo := bool(opts.get("useMeshTopology", true))
	var opposite := {}
	for k in range(0, indices.size(), 3):
		for j in 3:
			var a := indices[k + j]
			var b := indices[k + (j + 1) % 3]
			var c := indices[k + (j + 2) % 3]
			if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= count:
				return {}
			var key := Vector2i(mini(a, b), maxi(a, b))
			if opposite.has(key):
				var oa: int = c
				var ob: int = int(opposite[key])
				var edge := verts[b] - verts[a]
				var u := verts[oa] - verts[a]
				var v := verts[ob] - verts[a]
				var n := edge.cross(u)
				var m := v.cross(edge)
				if n.length_squared() >= 1e-16 and m.length_squared() >= 1e-16:
					var wa := m.length() / (n.length() + m.length())
					var wb := 1.0 - wa
					var center := u * wa + v * wb
					var wd := -center.dot(edge) / edge.length_squared()
					var wc := -1.0 - wd
					var total := wa*wa*movable[oa] + wb*wb*movable[ob] + wc*wc*movable[a] + wd*wd*movable[b]
					if total >= 1e-8:
						var bisector := (n.normalized() + m.normalized()).normalized()
						var inv_area := edge.length_squared() / (n.length() * m.length())
						var curvature := -center.dot(bisector) * inv_area * 0.01 * b_curv * (1.0 - b_flat * 0.85)
						var t_q := 0.25 * (depth_t[oa] + depth_t[ob] + depth_t[a] + depth_t[b])
						var bk := bnd_k * eval_spring_curve(t_q, bnd_cv)
						quads.append_array([oa, ob, a, b, wa, wb, wc, wd, -bk * mass / total, curvature])
				continue
			opposite[key] = c
			neighbours[a].append(b)
			neighbours[b].append(a)
			var free := movable[a] + movable[b]
			if free > 0:
				var cm := verts[a].distance_to(verts[b]) * 100.0
				var ek := std_k * eval_spring_curve(0.5 * (depth_t[a] + depth_t[b]), std_cv)
				if cm > 1e-4:
					var ed := (verts[b] - verts[a]).normalized()
					if absf(ed.y) < 0.5:
						ek *= lat_k
					elif absf(ed.y) < 0.82 and shear_k < 0.999:
						ek *= shear_k
				links.append_array([a, b, cm, ek * mass / free])
	var seen := {}
	for start in count:
		if seen.has(start):
			continue
		var island := [start]
		var pins: Array[int] = []
		seen[start] = true
		var cur := 0
		while cur < island.size():
			var idx_i: int = island[cur]
			cur += 1
			if movable[idx_i] == 0:
				pins.append(idx_i)
			for nb in neighbours[idx_i]:
				if not seen.has(nb):
					seen[nb] = true
					island.append(nb)
		if pins.is_empty():
			continue
		for idx_i in island:
			if movable[idx_i] == 0:
				continue
			var nearest := -1
			var best_d := INF
			for pin in pins:
				var d := verts[idx_i].distance_to(verts[pin])
				if d < best_d:
					best_d = d
					nearest = pin
			if nearest >= 0:
				var tk := str_k * eval_spring_curve(depth_t[idx_i], str_cv)
				tethers.append_array([nearest, idx_i, best_d * 100.0 * (1.0 + allowed), tk])
	if links.is_empty() or quads.is_empty() or tethers.is_empty():
		return {}
	var damp_step := clampf(float(opts.damping), 0.0, 0.99)
	var damp_sec := clampf(1.0 - pow(1.0 - damp_step, 60.0), 0.0, 0.999)
	var normal_cm := travel_cm
	if bool(opts.get("useMaxNormalDist", false)):
		var cap_cm := maxf(0.0, float(opts.get("maxNormalDistCm", 25.0)))
		normal_cm = PackedFloat32Array()
		normal_cm.resize(travel_cm.size())
		for i in travel_cm.size():
			normal_cm[i] = minf(travel_cm[i], cap_cm)
	return {
		"links": links,
		"tethers": tethers,
		"quads": quads,
		"normalCm": normal_cm,
		"motion": PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
		"transferMotion": false,
		"dampingPerSecond": damp_sec,
	}

func _rebuild_ten_part(idx: int) -> bool:
	if not model is Ten or idx < 0 or idx >= ten_parts.size():
		return false
	var tp: Dictionary = ten_parts[idx]
	var part: Dictionary = model.parts[idx]
	var opts: Dictionary = (tp.default_settings as Dictionary).duplicate(true)
	var std_cv: Dictionary = tp.standard_curve
	var str_cv: Dictionary = tp.stretch_curve
	var bnd_cv: Dictionary = tp.bend_curve
	var rng_cv: Dictionary = tp.local_range_curve
	opts.standardStiffness = clampf(float(tp.stiffness), 0.0, 1.0)
	opts.stretchStiffness = clampf(float(tp.stretch_stiffness), 0.0, 1.0)
	opts.allowedStretch = clampf(float(tp.allowed_stretch), 0.0, 0.5)
	opts.bendStiffness = clampf(float(tp.bend_stiffness), 0.0, 1.0)
	opts.stiffness = clampf(float(tp.local_range_stiffness), 0.0, 1.0)
	opts.damping = clampf(float(tp.damping), 0.0, 1.0)
	opts.particleFriction = clampf(float(tp.particle_friction), 0.0, 1.0)
	opts.particleRadius = clampf(float(tp.particle_radius), 0.0, 5.0)
	opts.worldDampingLocation = clampf(float(tp.world_damp_loc), 0.0, 1.0)
	opts.worldDampingRotation = clampf(float(tp.world_damp_rot), 0.0, 1.0)
	opts.enableStandard = bool(tp.enable_standard)
	opts.enableStretch = bool(tp.enable_stretch)
	opts.enableBend = bool(tp.enable_bend)
	opts.subSteps = clampi(int(tp.substeps), 1, 4)
	opts.useMaxNormalDist = bool(tp.use_max_normal_dist)
	opts.maxNormalDistCm = float(tp.max_normal_dist) * 100.0
	opts.particleMass = clampf(float(tp.get("particle_mass", 15.0)), 0.01, 50.0)
	opts.fixedVertexAlpha = clampi(int(tp.get("fixed_vertex_alpha", 10)), 0, 255)
	opts.doubleSided = bool(tp.get("double_sided", true))
	opts.useFixedTimeStep = bool(tp.get("use_fixed_timestep", true))
	opts.targetFramerate = clampf(float(tp.get("target_framerate", 60.0)), 15.0, 240.0)
	opts.teleportVelocity = clampf(float(tp.get("teleport_velocity", 1500.0)), 0.0, 5000.0)
	opts.resetAfterTeleport = bool(tp.get("reset_after_teleport", true))
	opts.simulationMethod = clampi(int(tp.get("simulation_method", 0)), 0, 2)
	opts.shearStiffness = clampf(float(tp.get("shear_stiffness", 1.0)), 0.0, 1.0)
	opts.stretchLimit = clampf(float(tp.get("stretch_limit", 1.0)), 0.5, 2.0)
	opts.compressionLimit = clampf(float(tp.get("compression_limit", 1.0)), 0.5, 1.0)
	opts.stretchRigidFactor = clampf(float(tp.get("stretch_rigid_factor", 0.0)), 0.0, 1.0)
	opts.bendCurvature = clampf(float(tp.get("bend_curvature", 1.0)), 0.0, 2.0)
	opts.bendFlatness = clampf(float(tp.get("bend_flatness", 0.0)), 0.0, 1.0)
	opts.bendMaxAngleDeg = clampf(float(tp.get("bend_max_angle_deg", 180.0)), 1.0, 180.0)
	opts.useMeshTopology = bool(tp.get("use_mesh_topology", true))
	var lat_k_t := clampf(float(tp.lateral_stiffness), 0.0, 1.0)
	var lr_max_cm := float(tp.get("local_range_max_cm", -1.0))
	var pin_mode_t := int(tp.get("pin_mode", 0))
	var top_band_t := clampf(float(tp.get("top_pin_band", 0.10)), 0.0, 0.5)
	var fva_t := float(clampi(int(tp.get("fixed_vertex_alpha", 10)), 0, 255)) / 255.0
	var r_scale := clampf(float(tp.local_range_scale), 0.2, 3.0)
	var en_range := bool(tp.enable_local_range)
	var use_cv := bool(tp.use_alpha_curve)
	var cv: Dictionary = tp.alpha_curve
	var fe := clampf(float(cv.get("fixed_end", 0.10)), 0.0, 0.92)
	if part.has("ribbons"):
		opts.standardStiffness = clampf(opts.standardStiffness * mean_spring_curve(std_cv), 0.0, 1.0)
		opts.stretchStiffness = clampf(opts.stretchStiffness * mean_spring_curve(str_cv), 0.0, 1.0)
		opts.bendStiffness = clampf(opts.bendStiffness * mean_spring_curve(bnd_cv), 0.0, 1.0)
		opts.railWidth = Ten.Ribbon.WIDTH
		opts.maxTravelCm = 500.0 if not en_range else maxf(45.0 * r_scale * mean_spring_curve(rng_cv), 0.5)
		var a_cfg: Dictionary = opts.get("vertexAlphaA", {"x": 0.15, "y": 0.5})
		var b_cfg: Dictionary = opts.get("vertexAlphaB", {"x": 0.3, "y": 1.0})
		var staged_ribs: Array = []
		var staged_alphas: Array = []
		var rb_sel: Array = tp.get("root_bones", [])
		for rib in part.ribbons:
			var r_ids: PackedInt32Array = rib.ids
			var start_k := 0
			for k in range(maxi(0, r_ids.size() - 1)):
				var b_idx := int(r_ids[k])
				if b_idx >= 0 and b_idx < model.bones.size() and rb_sel.has(model.bones[b_idx]):
					start_k = k
			var ra := PackedFloat32Array()
			var movable := 0
			for ri in rib.centers.size():
				if ri <= start_k:
					ra.append_array([0.0, 0.0, 0.0])
					continue
				var t_r := float(ri - start_k) / maxf(1.0, float(rib.ids.size() - start_k))
				var w_r := 0.0
				if use_cv:
					if t_r > fe + 0.002:
						var mob := clampf(1.0 - eval_alpha_curve(t_r, cv), 0.0, 1.0)
						w_r = 0.0 if mob <= 0.04 else mob
				else:
					w_r = remap(t_r, 0.0, float(a_cfg.x), 0.0, float(a_cfg.y)) if t_r < float(a_cfg.x) else remap(minf(t_r, float(b_cfg.x)), float(a_cfg.x), float(b_cfg.x), float(a_cfg.y), float(b_cfg.y))
				if w_r > 0.01:
					movable += 1
				ra.append_array([w_r, w_r, w_r])
			if movable == 0 and rib.centers.size() > 1:
				var tip_idx: int = (rib.centers.size() - 1) * 3
				ra[tip_idx] = 0.25; ra[tip_idx + 1] = 0.25; ra[tip_idx + 2] = 0.25
			opts.packedConstraints = true
			var rc := Ten.Cloth.new()
			if not rc.configure(rib.rest, rib.cloth.triangles, ra, opts):
				return false
			staged_ribs.append(rc)
			staged_alphas.append(ra)
		for r_i in staged_ribs.size():
			part.ribbons[r_i].cloth = staged_ribs[r_i]
		tp.ribbon_alphas = staged_alphas
		_resume_reset = true
		return true
	var use_custom_rb := bool(tp.get("root_bones_custom", false)) and (tp.custom_alpha as PackedFloat32Array).size() == (tp.default_alpha as PackedFloat32Array).size()
	var def_al: PackedFloat32Array = tp.custom_alpha if use_custom_rb else tp.default_alpha
	var def_tr: PackedFloat32Array = tp.custom_travel if use_custom_rb else tp.default_travel
	var depth_t: PackedFloat32Array = tp.depth_t
	var next_al := def_al.duplicate()
	var next_tr := PackedFloat32Array()
	next_tr.resize(def_tr.size())
	var movable_s := 0
	for v in def_tr.size():
		if not use_cv:
			next_tr[v] = def_tr[v] * r_scale
			if en_range and next_al[v] > 0.01 and next_tr[v] > 0.0:
				next_tr[v] = maxf(next_tr[v] * eval_spring_curve(depth_t[v], rng_cv), 0.05)
			if not en_range and next_al[v] > 0.01:
				next_tr[v] = 500.0
		elif def_tr[v] <= 0.0 or depth_t[v] <= fe + 0.002:
			next_al[v] = 0.0
			next_tr[v] = 0.0
		else:
			var mob_s := clampf(1.0 - eval_alpha_curve(depth_t[v], cv), 0.0, 1.0)
			if mob_s <= maxf(0.04, fva_t):
				next_al[v] = 0.0
				next_tr[v] = 0.0
			else:
				next_al[v] = mob_s
				next_tr[v] = 500.0 if not en_range else maxf(maxf(def_tr[v], 6.0) * r_scale * (0.15 + 0.85 * mob_s) * eval_spring_curve(depth_t[v], rng_cv), 0.05)
		if pin_mode_t == 1 and depth_t[v] <= top_band_t:
			next_al[v] = 0.0
			next_tr[v] = 0.0
		if en_range and lr_max_cm >= 0.0 and next_tr[v] > 0.0:
			next_tr[v] = minf(next_tr[v], lr_max_cm)
		if next_al[v] > 0.01 and next_tr[v] > 0.0:
			movable_s += 1
	if movable_s <= 0:
		return false
	opts.travelCm = next_tr
	# TEN 파트별 충돌 활성 그래프 마스크 주입.
	var en_col_t := bool(tp.get("enable_collision", true))
	var col_act_t := clampf(float(tp.get("collision_active", 1.0)), 0.0, 1.0)
	var col_cv_t: Dictionary = tp.get("collision_curve", Panels.DEFAULT_SPRING_CURVE)
	opts.collisionMask = _eval_collision_mask(depth_t, next_al, en_col_t, col_act_t, col_cv_t)
	var use_curve_profile := not (is_flat_spring_curve(std_cv) and is_flat_spring_curve(str_cv) and is_flat_spring_curve(bnd_cv)) or bool(tp.use_max_normal_dist) or lat_k_t < 0.999 or float(opts.shearStiffness) < 0.999 or absf(float(opts.stretchLimit) - 1.0) > 0.001 or absf(float(opts.compressionLimit) - 1.0) > 0.001 or absf(float(opts.bendCurvature) - 1.0) > 0.001 or float(opts.bendFlatness) > 0.001 or float(opts.bendMaxAngleDeg) < 179.9 or float(opts.stretchRigidFactor) > 0.001
	var mesh_verts: PackedVector3Array = part.proxy.vertices if part.has("proxy") else part.vertices
	var mesh_indices: PackedInt32Array = part.proxy.indices if part.has("proxy") else part.indices
	opts.packedConstraints = true
	var next_cloth := Ten.Cloth.new()
	var configured := false
	if use_curve_profile:
		var prof := _build_ten_mesh_profile(mesh_verts, mesh_indices, next_al, next_tr, depth_t, opts, std_cv, str_cv, bnd_cv, lat_k_t)
		if not prof.is_empty():
			var p_opts := opts.duplicate()
			p_opts.subSteps = 1
			p_opts.sourceMotion = false
			p_opts.constraintProfile = prof
			if next_cloth.configure(mesh_verts, mesh_indices, next_al, p_opts):
				var zeros := PackedVector3Array()
				zeros.resize(mesh_verts.size())
				next_cloth.solver.set_reference_normals(zeros)
				configured = true
		if not configured:
			var f_opts := opts.duplicate()
			f_opts.standardStiffness = clampf(opts.standardStiffness * mean_spring_curve(std_cv), 0.0, 1.0)
			f_opts.stretchStiffness = clampf(opts.stretchStiffness * mean_spring_curve(str_cv), 0.0, 1.0)
			f_opts.bendStiffness = clampf(opts.bendStiffness * mean_spring_curve(bnd_cv), 0.0, 1.0)
			configured = next_cloth.configure(mesh_verts, mesh_indices, next_al, f_opts)
	else:
		configured = next_cloth.configure(mesh_verts, mesh_indices, next_al, opts)
	if not configured:
		return false
	if tp.enable_stitch and float(tp.stitch_stiffness) > 0.001:
		var rows := PackedFloat32Array()
		for pair in tp.stitch_pairs:
			var a := int(pair[0])
			var b := int(pair[1])
			var depth := 0.5 * (depth_t[a] + depth_t[b])
			var strength := clampf(float(tp.stitch_stiffness) * eval_spring_curve(depth, tp.stitch_curve), 0.0, 1.0)
			rows.append_array([a, b, float(pair[2]) + float(tp.allowed_stitch_distance), strength])
		if not next_cloth.solver.set_stitches(rows):
			return false
	if part.has("proxy"):
		var p_mesh: Dictionary = part.proxy
		var r_trav := PackedFloat32Array()
		var base_rt: PackedFloat32Array = p_mesh.travel
		r_trav.resize(base_rt.size())
		for rv in base_rt.size():
			var bt: float = base_rt[rv]
			r_trav[rv] = 0.0 if bt <= 0.0 else (500.0 if not en_range else bt * r_scale)
		if not next_cloth.solver.has_method("bind_render") or not next_cloth.solver.bind_render(p_mesh.ids, p_mesh.influence, r_trav):
			return false
		part.cloth = next_cloth
		p_mesh.alpha = next_al
		_resume_reset = true
		return true
	part.cloth = next_cloth
	part.alpha = next_al
	_resume_reset = true
	return true

func _apply_ten_tuning(params: Dictionary) -> bool:
	var required_keys := ["stiffness", "stretch_stiffness", "bend_stiffness", "damping",
		"particle_friction", "radius_scale", "enabled", "gravity_scale",
		"wind_strength", "wind_azimuth_deg", "wind_elevation_deg", "wind_freq", "wind_gust"]
	for key in required_keys:
		if not params.has(key):
			return false
		var value: Variant = params[key]
		if key == "enabled":
			if not value is bool:
				return false
		elif not (value is int or value is float) or not is_finite(float(value)):
			return false
	var raw_range: Variant = params.get("local_range_scale", params.get("travel_scale", 1.0))
	if not (raw_range is int or raw_range is float) or not is_finite(float(raw_range)):
		return false
	var next := _normalize_legacy_patch(params)
	next.stiffness = clampf(float(next.stiffness), 0.0, 1.0)
	next.stretch_stiffness = clampf(float(next.stretch_stiffness), 0.0, 1.0)
	next.bend_stiffness = clampf(float(next.bend_stiffness), 0.0, 1.0)
	next.damping = clampf(float(next.damping), 0.0, 1.0)
	next.particle_friction = clampf(float(next.particle_friction), 0.0, 1.0)
	var range_scale := clampf(float(raw_range), 0.2, 3.0)
	next.travel_scale = range_scale
	next.local_range_scale = range_scale
	next.radius_scale = clampf(float(next.radius_scale), 0.8, 1.2)
	next.wind_strength = clampf(float(next.wind_strength), 0.0, 3.0)
	next.gravity_scale = clampf(float(next.gravity_scale), 0.0, 2.0)
	next.wind_azimuth_deg = clampf(float(next.wind_azimuth_deg), -180.0, 180.0)
	next.wind_elevation_deg = clampf(float(next.wind_elevation_deg), -45.0, 60.0)
	next.wind_freq = clampf(float(next.wind_freq), 0.5, 12.0)
	next.wind_gust = clampf(float(next.wind_gust), 0.0, 1.5)
	if next.has("selected_part") and next.selected_part is String:
		selected_part = str(next.selected_part)
	var baseline: Dictionary = _tuning if _tuning_ready else get_tuning_defaults()
	if _tuning_ready and not bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)) and bool(next.enabled):
		_resume_reset = true
	gravity_scale = float(next.gravity_scale)
	radius_scale = float(next.radius_scale)
	_tuning = next
	_tuning_ready = true
	var global_patch := {}
	for k in ["stiffness", "lateral_stiffness", "shear_stiffness", "stretch_limit", "compression_limit", "stretch_stiffness", "allowed_stretch", "stretch_rigid_factor", "bend_stiffness", "bend_curvature", "bend_flatness", "bend_max_angle_deg", "stitch_stiffness", "allowed_stitch_distance", "damping", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "local_range_scale", "local_range_max_cm", "local_range_stiffness", "min_normal_dist", "max_normal_dist", "normal_stiffness", "pin_mode", "fixed_vertex_alpha", "top_pin_band", "particle_mass", "dummy_bone_length", "limit_angle", "target_framerate", "teleport_velocity", "min_translation_blend", "max_translation_blend", "simulation_method", "iterations", "substeps", "slow_motion_factor", "gravity_scale"]:
		if next.has(k) and not is_equal_approx(float(next[k]), float(baseline.get(k, float(next[k])))):
			global_patch[k] = float(next[k])
	if bool(next.enabled) != bool(baseline.get("enabled", true)):
		global_patch["enabled"] = bool(next.enabled)
	for flag in ["enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "use_min_normal_dist", "use_max_normal_dist", "standard_use_substep", "stretch_use_substep", "bend_use_substep", "stitch_use_substep", "double_sided", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep", "reset_after_teleport", "use_blend_translation"]:
		if next.has(flag) and next[flag] is bool and bool(next[flag]) != bool(baseline.get(flag, false if (flag.begins_with("use_") or flag.ends_with("_substep") or flag == "enable_stitch") else true)):
			global_patch[flag] = bool(next[flag])
	for ckey in Panels.SPRING_CURVE_KEYS:
		if next.has(ckey) and next[ckey] is Dictionary:
			global_patch[ckey] = next[ckey]
	if not global_patch.is_empty():
		for tp in ten_parts:
			apply_part_tuning(str(tp.id), global_patch)
	if next.has("part_params") and next.part_params is Dictionary:
		var pp_all: Dictionary = next.part_params
		for pid in pp_all:
			if pp_all[pid] is Dictionary:
				apply_part_tuning(str(pid), pp_all[pid])
	return true

func apply_tuning(params: Dictionary) -> bool:
	for flag in ["local_patch_contact", "swept_patch_contact"]:
		if params.has(flag) and (not params[flag] is bool or (params[flag] and not waist and not countess_hair)):
			return false
	if model is Ten:
		return _apply_ten_tuning(params)
	if not model is Paragon:
		return false
	var required_keys := ["stiffness", "stretch_stiffness", "bend_stiffness", "damping",
		"particle_friction", "radius_scale", "enabled", "gravity_scale",
		"wind_strength", "wind_azimuth_deg", "wind_elevation_deg", "wind_freq", "wind_gust"]
	for key in required_keys:
		if not params.has(key):
			return false
		var value: Variant = params[key]
		if key == "enabled":
			if not value is bool:
				return false
		elif not (value is int or value is float) or not is_finite(float(value)):
			return false
	if not params.has("local_range_scale") and not params.has("travel_scale"):
		return false
	var raw_range: Variant = params.get("local_range_scale", params.get("travel_scale", 1.0))
	if not (raw_range is int or raw_range is float) or not is_finite(float(raw_range)):
		return false
	var next := _normalize_legacy_patch(params)
	next.stiffness = clampf(float(next.stiffness), 0.0, 1.0)
	next.stretch_stiffness = clampf(float(next.stretch_stiffness), 0.0, 1.0)
	next.bend_stiffness = clampf(float(next.bend_stiffness), 0.0, 1.0)
	next.damping = clampf(float(next.damping), 0.0, 1.0)
	next.particle_friction = clampf(float(next.particle_friction), 0.0, 1.0)
	var range_scale := clampf(float(raw_range), 0.2, 3.0)
	next.travel_scale = range_scale
	next.local_range_scale = range_scale
	next.radius_scale = clampf(float(next.radius_scale), 0.8, 1.2)
	next.wind_strength = clampf(float(next.wind_strength), 0.0, 3.0)
	next.gravity_scale = clampf(float(next.gravity_scale), 0.0, 2.0)
	next.wind_azimuth_deg = clampf(float(next.wind_azimuth_deg), -180.0, 180.0)
	next.wind_elevation_deg = clampf(float(next.wind_elevation_deg), -45.0, 60.0)
	next.wind_freq = clampf(float(next.wind_freq), 0.5, 12.0)
	next.wind_gust = clampf(float(next.wind_gust), 0.0, 1.5)
	if next.has("wind_scale") and (next.wind_scale is int or next.wind_scale is float) and is_finite(float(next.wind_scale)):
		main_wind_scale = clampf(float(next.wind_scale), 0.0, 2.5)
	if next.has("selected_part") and next.selected_part is String:
		selected_part = str(next.selected_part)
	if next.has("use_alpha_curve") and next.use_alpha_curve is bool:
		main_use_curve = bool(next.use_alpha_curve)
	if next.has("alpha_curve") and next.alpha_curve is Dictionary:
		main_curve = sanitize_curve(next.alpha_curve, main_curve)
	if next.has("enable_standard") and next.enable_standard is bool:
		main_enable_standard = bool(next.enable_standard)
	if next.has("enable_stretch") and next.enable_stretch is bool:
		main_enable_stretch = bool(next.enable_stretch)
	if next.has("enable_bend") and next.enable_bend is bool:
		main_enable_bend = bool(next.enable_bend)
	if next.has("enable_local_range") and next.enable_local_range is bool:
		main_enable_local_range = bool(next.enable_local_range)
	if next.has("enable_collision") and next.enable_collision is bool:
		main_enable_collision = bool(next.enable_collision)
	if next.has("collision_active") and (next.collision_active is int or next.collision_active is float) and is_finite(float(next.collision_active)):
		main_collision_active = clampf(float(next.collision_active), 0.0, 1.0)
	if next.has("use_min_normal_dist") and next.use_min_normal_dist is bool:
		main_use_min_nd = bool(next.use_min_normal_dist)
	if next.has("min_normal_dist") and (next.min_normal_dist is int or next.min_normal_dist is float) and is_finite(float(next.min_normal_dist)):
		main_min_nd = clampf(float(next.min_normal_dist), -0.20, 0.05)
	if next.has("use_max_normal_dist") and next.use_max_normal_dist is bool:
		main_use_max_nd = bool(next.use_max_normal_dist)
	if next.has("max_normal_dist") and (next.max_normal_dist is int or next.max_normal_dist is float) and is_finite(float(next.max_normal_dist)):
		main_max_nd = clampf(float(next.max_normal_dist), 0.0, 0.5)
	if next.has("normal_stiffness") and (next.normal_stiffness is int or next.normal_stiffness is float) and is_finite(float(next.normal_stiffness)):
		main_normal_stiffness = clampf(float(next.normal_stiffness), 0.0, 1.0)
	if next.has("lateral_stiffness") and (next.lateral_stiffness is int or next.lateral_stiffness is float) and is_finite(float(next.lateral_stiffness)):
		main_lateral_stiffness = clampf(float(next.lateral_stiffness), 0.0, 1.0)
	if next.has("iterations") and (next.iterations is int or next.iterations is float):
		main_iterations = clampi(int(next.iterations), 1, 6)
	if next.has("substeps") and (next.substeps is int or next.substeps is float):
		main_substeps = clampi(int(next.substeps), 1, 4)
	if next.has("slow_motion_factor") and (next.slow_motion_factor is int or next.slow_motion_factor is float) and is_finite(float(next.slow_motion_factor)):
		main_slow_motion_factor = clampf(float(next.slow_motion_factor), 0.05, 2.0)
	var main_cv_changed := false
	for ckey in Panels.SPRING_CURVE_KEYS:
		if next.has(ckey) and next[ckey] is Dictionary:
			var sc := sanitize_spring_curve(next[ckey], main_spring_curves[ckey])
			if sc != main_spring_curves[ckey]:
				main_spring_curves[ckey] = sc
				main_cv_changed = true

	var actor := model as Paragon
	var cfg: Dictionary = actor.sim_settings.duplicate(true)
	cfg.standardStiffness = next.stiffness
	cfg.stretchStiffness = next.stretch_stiffness
	cfg.bendStiffness = next.bend_stiffness
	cfg.damping = next.damping
	cfg.particleFriction = next.particle_friction
	if next.has("allowed_stretch") and (next.allowed_stretch is int or next.allowed_stretch is float):
		cfg.allowedStretch = clampf(float(next.allowed_stretch), 0.0, 0.5)
	if next.has("particle_radius") and (next.particle_radius is int or next.particle_radius is float):
		cfg.particleRadius = clampf(float(next.particle_radius), 0.0, 5.0)
	if next.has("world_damp_loc") and (next.world_damp_loc is int or next.world_damp_loc is float):
		cfg.worldDampingLocation = clampf(float(next.world_damp_loc), 0.0, 1.0)
	if next.has("world_damp_rot") and (next.world_damp_rot is int or next.world_damp_rot is float):
		cfg.worldDampingRotation = clampf(float(next.world_damp_rot), 0.0, 1.0)
	if next.has("local_range_stiffness") and (next.local_range_stiffness is int or next.local_range_stiffness is float):
		cfg.stiffness = clampf(float(next.local_range_stiffness), 0.0, 1.0)
	cfg.enableStandard = main_enable_standard
	cfg.enableStretch = main_enable_stretch
	cfg.enableBend = main_enable_bend
	cfg.enableLocalRange = main_enable_local_range
	cfg.lateralStiffness = main_lateral_stiffness
	cfg.useMaxNormalDist = main_use_max_nd
	cfg.maxNormalDistCm = main_max_nd * 100.0
	cfg.standardCurve = (main_spring_curves.standard_curve as Dictionary).duplicate(true)
	cfg.stretchCurve = (main_spring_curves.stretch_curve as Dictionary).duplicate(true)
	cfg.bendCurve = (main_spring_curves.bend_curve as Dictionary).duplicate(true)
	var main_col_cv: Dictionary = main_spring_curves.get("collision_curve", Panels.DEFAULT_SPRING_CURVE)
	if (not main_enable_collision) or main_collision_active < 0.999 or not is_flat_spring_curve(main_col_cv) or actor.sim_settings.has("collisionMask"):
		cfg.collisionMask = _eval_collision_mask(actor.sim_depth_t, actor.sim_alpha, main_enable_collision, main_collision_active, main_col_cv)
	var computed := _compute_main_alpha_travel(actor, range_scale)
	var next_alpha: PackedFloat32Array = computed.alpha
	var next_travel: PackedFloat32Array = computed.travel
	var rebuild := main_cv_changed or cfg != actor.sim_settings or next_travel != actor.sim_travel_cm or next_alpha != actor.sim_alpha
	if rebuild:
		if int(computed.movable) <= 0:
			return false
		var previous_cfg: Dictionary = actor.sim_settings
		var previous_travel: PackedFloat32Array = actor.sim_travel_cm
		var previous_alpha: PackedFloat32Array = actor.sim_alpha
		actor.sim_settings = cfg
		actor.sim_travel_cm = next_travel
		actor.sim_alpha = next_alpha
		if not actor.reconfigure_cloak_alpha():
			actor.sim_settings = previous_cfg
			actor.sim_travel_cm = previous_travel
			actor.sim_alpha = previous_alpha
			return false
		_resume_reset = true
	if _tuning_ready and not bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)) and bool(next.enabled):
		_resume_reset = true
	gravity_scale = float(next.gravity_scale)
	straps_gravity_scale = gravity_scale
	radius_scale = float(next.radius_scale)
	actor.collider_radius_scale = radius_scale
	if params.has("local_patch_contact") or params.has("swept_patch_contact"):
		set_patch_contact(params.get("local_patch_contact", _patch_contact != null and _patch_contact.local_enabled),
				params.get("swept_patch_contact", _patch_contact != null and _patch_contact.sweep_enabled))
	if armor:
		for kind in ["armor", "tassel", "hair"]:
			if armor.group_tuning.has(kind):
				armor.group_tuning[kind]["gravity_scale"] = gravity_scale
	if next.has("part_params") and next.part_params is Dictionary:
		var pp_all: Dictionary = next.part_params
		for pid in pp_all:
			if pp_all[pid] is Dictionary:
				apply_part_tuning(str(pid), pp_all[pid])
	_tuning = next
	_tuning_ready = true
	return true

func apply_part_tuning(part_id: String, patch: Dictionary) -> bool:
	if model is Ten:
		patch = _normalize_legacy_patch(patch)
		if part_id == "all":
			if patch.has("enabled") and _tuning_ready:
				_tuning["enabled"] = bool(patch.enabled)
			if patch.has("gravity_scale"):
				gravity_scale = clampf(float(patch.gravity_scale), 0.0, 2.0)
				if _tuning_ready:
					_tuning["gravity_scale"] = gravity_scale
			if patch.has("radius_scale"):
				radius_scale = clampf(float(patch.radius_scale), 0.8, 1.2)
				if _tuning_ready:
					_tuning["radius_scale"] = radius_scale
			for flag in ["enable_standard", "enable_stretch", "enable_bend", "enable_local_range"]:
				if patch.has(flag) and _tuning_ready:
					_tuning[flag] = bool(patch[flag])
			if _tuning_ready:
				for k in ["stiffness", "stretch_stiffness", "allowed_stretch", "bend_stiffness", "damping", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "local_range_stiffness"]:
					if patch.has(k):
						_tuning[k] = float(patch[k])
				if patch.has("local_range_scale") or patch.has("travel_scale"):
					var rv_all := clampf(float(patch.get("local_range_scale", patch.get("travel_scale", _tuning.get("local_range_scale", 1.0)))), 0.2, 3.0)
					_tuning["local_range_scale"] = rv_all
					_tuning["travel_scale"] = rv_all
			var ok_all := true
			for tp in ten_parts:
				if not apply_part_tuning(str(tp.id), patch):
					ok_all = false
			return ok_all
		var idx := -1
		for i in ten_parts.size():
			if str(ten_parts[i].id) == part_id:
				idx = i
				break
		if idx < 0:
			return false
		var tp: Dictionary = ten_parts[idx]
		var prev := tp.duplicate(true)
		var rebuild := false
		if patch.has("enabled"):
			var was_e := bool(tp.enabled)
			tp.enabled = bool(patch.enabled)
			if tp.enabled and not was_e:
				_resume_reset = true
		if patch.has("wind_scale"):
			tp.wind_scale = clampf(float(patch.wind_scale), 0.0, 2.5)
		if patch.has("gravity_scale"):
			tp.gravity_scale = clampf(float(patch.gravity_scale), 0.0, 2.0)
		for flag in ["enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "enable_collision", "use_min_normal_dist", "use_max_normal_dist", "standard_use_substep", "stretch_use_substep", "bend_use_substep", "stitch_use_substep", "double_sided", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep", "reset_after_teleport", "use_blend_translation"]:
			if patch.has(flag):
				var nv := bool(patch[flag])
				if nv != bool(tp.get(flag, false)):
					tp[flag] = nv
					if flag in ["enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "enable_collision", "use_max_normal_dist", "use_mesh_topology", "use_fixed_timestep", "reset_after_teleport"]:
						rebuild = true
		for k in ["stiffness", "lateral_stiffness", "shear_stiffness", "stretch_stiffness", "stretch_rigid_factor", "bend_stiffness", "bend_flatness", "stitch_stiffness", "collision_active", "damping", "particle_friction", "local_range_stiffness", "world_damp_loc", "world_damp_rot", "normal_stiffness", "min_translation_blend", "max_translation_blend"]:
			if patch.has(k):
				var fv := clampf(float(patch[k]), 0.0, 1.0)
				if not is_equal_approx(fv, float(tp.get(k, fv))):
					tp[k] = fv
					if k not in ["normal_stiffness", "min_translation_blend", "max_translation_blend"]:
						rebuild = true
		for pair in [["stretch_limit", 0.5, 2.0, true], ["compression_limit", 0.5, 1.0, true], ["bend_curvature", 0.0, 2.0, true], ["bend_max_angle_deg", 1.0, 180.0, true], ["allowed_stitch_distance", 0.0, 0.5, true], ["local_range_max_cm", -1.0, 100.0, true], ["top_pin_band", 0.0, 0.5, true], ["particle_mass", 0.01, 50.0, true], ["dummy_bone_length", 0.0, 20.0, false], ["limit_angle", 0.0, 180.0, false], ["target_framerate", 15.0, 240.0, true], ["teleport_velocity", 0.0, 5000.0, true]]:
			var pk: String = pair[0]
			if patch.has(pk):
				var pv := clampf(float(patch[pk]), float(pair[1]), float(pair[2]))
				if not is_equal_approx(pv, float(tp.get(pk, pv))):
					tp[pk] = pv
					if bool(pair[3]):
						rebuild = true
		for ipair in [["pin_mode", 0, 1, true], ["fixed_vertex_alpha", 0, 255, true], ["simulation_method", 0, 2, true]]:
			var ik: String = ipair[0]
			if patch.has(ik):
				var iv := clampi(int(patch[ik]), int(ipair[1]), int(ipair[2]))
				if iv != int(tp.get(ik, iv)):
					tp[ik] = iv
					if bool(ipair[3]):
						rebuild = true
		if patch.has("min_normal_dist"):
			tp.min_normal_dist = clampf(float(patch.min_normal_dist), -0.20, 0.05)
		if patch.has("max_normal_dist"):
			var mv := clampf(float(patch.max_normal_dist), 0.0, 0.35)
			if not is_equal_approx(mv, float(tp.max_normal_dist)):
				tp.max_normal_dist = mv
				if bool(tp.use_max_normal_dist):
					rebuild = true
		if patch.has("iterations"):
			tp.iterations = clampi(int(patch.iterations), 1, 6)
		if patch.has("substeps"):
			var sv := clampi(int(patch.substeps), 1, 4)
			if sv != int(tp.substeps):
				tp.substeps = sv
				rebuild = true
		if patch.has("slow_motion_factor"):
			tp.slow_motion_factor = clampf(float(patch.slow_motion_factor), 0.05, 2.0)
		if patch.has("allowed_stretch"):
			var av := clampf(float(patch.allowed_stretch), 0.0, 0.5)
			if not is_equal_approx(av, float(tp.allowed_stretch)):
				tp.allowed_stretch = av
				rebuild = true
		if patch.has("particle_radius"):
			var pr := clampf(float(patch.particle_radius), 0.0, 5.0)
			if not is_equal_approx(pr, float(tp.particle_radius)):
				tp.particle_radius = pr
				rebuild = true
		for ckey in Panels.SPRING_CURVE_KEYS:
			if patch.has(ckey) and patch[ckey] is Dictionary:
				var sc := sanitize_spring_curve(patch[ckey], tp[ckey])
				if sc != tp[ckey]:
					tp[ckey] = sc
					rebuild = true
		if patch.has("local_range_scale") or patch.has("travel_scale"):
			var rv := clampf(float(patch.get("local_range_scale", patch.get("travel_scale", tp.local_range_scale))), 0.2, 3.0)
			if not is_equal_approx(rv, float(tp.local_range_scale)):
				tp.local_range_scale = rv
				rebuild = true
		if patch.has("use_alpha_curve"):
			var uv := bool(patch.use_alpha_curve)
			if uv != bool(tp.use_alpha_curve):
				tp.use_alpha_curve = uv
				rebuild = true
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			tp.alpha_curve = sanitize_curve(patch.alpha_curve, tp.alpha_curve)
			tp.use_alpha_curve = bool(patch.get("use_alpha_curve", true))
			rebuild = true
		if patch.has("root_bones") and patch.root_bones is Array:
			var next_rb := _sanitize_root_bones(patch.root_bones, tp.available_root_bones, tp.default_root_bones)
			if next_rb != tp.root_bones:
				tp.root_bones = next_rb
				var is_def_rb := _same_string_set(next_rb, tp.default_root_bones)
				tp.root_bones_custom = not is_def_rb
				var p_ref: Dictionary = model.parts[idx]
				if p_ref.has("ribbons"):
					tp.depth_t = (tp.default_depth_t as PackedFloat32Array).duplicate()
				elif is_def_rb:
					tp.depth_t = (tp.default_depth_t as PackedFloat32Array).duplicate()
					tp.custom_alpha = PackedFloat32Array()
					tp.custom_travel = PackedFloat32Array()
				else:
					var rb_ids := _bone_names_to_ids(model.bones, next_rb)
					var mv_t: PackedVector3Array = p_ref.proxy.vertices if p_ref.has("proxy") else p_ref.vertices
					var mi_t: PackedInt32Array = p_ref.proxy.indices if p_ref.has("proxy") else p_ref.indices
					var mj_t: PackedInt32Array = p_ref.proxy.joints if p_ref.has("proxy") else p_ref.joints
					var mw_t: PackedFloat32Array = p_ref.proxy.weights if p_ref.has("proxy") else p_ref.weights
					var br_res := _compute_sim_mesh_bone_roots(mv_t, mi_t, mj_t, mw_t, model.rest, rb_ids, tp.default_alpha, tp.default_travel, 0.01)
					tp.depth_t = br_res.depth_t
					tp.custom_alpha = br_res.alpha
					tp.custom_travel = br_res.travel
				rebuild = true
		if rebuild and not _rebuild_ten_part(idx):
			ten_parts[idx] = prev
			return false
		return true
	if not model is Paragon:
		return false
	var actor := model as Paragon
	if part_id == "all":
		if patch.has("enabled"):
			var en := bool(patch.enabled)
			main_enabled = en
			straps_enabled = en
			if _tuning_ready:
				_tuning["enabled"] = en
			if armor:
				for kind in ["armor", "tassel", "hair"]:
					armor.group_tuning[kind]["enabled"] = en
		if patch.has("gravity_scale"):
			var gs := clampf(float(patch.gravity_scale), 0.0, 2.0)
			gravity_scale = gs
			straps_gravity_scale = gs
			if _tuning_ready:
				_tuning["gravity_scale"] = gs
			if armor:
				for kind in ["armor", "tassel", "hair"]:
					armor.group_tuning[kind]["gravity_scale"] = gs
		if patch.has("radius_scale"):
			radius_scale = clampf(float(patch.radius_scale), 0.8, 1.2)
			actor.collider_radius_scale = radius_scale
			if _tuning_ready:
				_tuning["radius_scale"] = radius_scale
		for flag in ["enable_standard", "enable_stretch", "enable_bend", "enable_local_range", "enable_collision"]:
			if patch.has(flag):
				var fv := bool(patch[flag])
				if _tuning_ready:
					_tuning[flag] = fv
				if not actor.strap_chains.is_empty():
					apply_part_tuning("straps", {flag: fv})
				if armor:
					for kind in ["armor", "tassel", "hair"]:
						armor.set_group_tuning(kind, {flag: fv}, bool(armor.group_tuning[kind].get("use_alpha_curve", false)), armor.group_tuning[kind].get("alpha_curve", DEFAULT_ALPHA_CURVE))
		return apply_part_tuning("main", patch)
	if part_id == "main":
		if patch.has("enabled"):
			var was_on := main_enabled
			main_enabled = bool(patch.enabled)
			if main_enabled and not was_on:
				_resume_reset = true
		if patch.has("enable_standard"): main_enable_standard = bool(patch.enable_standard)
		if patch.has("enable_stretch"): main_enable_stretch = bool(patch.enable_stretch)
		if patch.has("enable_bend"): main_enable_bend = bool(patch.enable_bend)
		if patch.has("enable_local_range"): main_enable_local_range = bool(patch.enable_local_range)
		if patch.has("enable_collision"): main_enable_collision = bool(patch.enable_collision)
		if patch.has("collision_active"): main_collision_active = clampf(float(patch.collision_active), 0.0, 1.0)
		if patch.has("wind_scale"):
			main_wind_scale = clampf(float(patch.wind_scale), 0.0, 2.5)
		if patch.has("gravity_scale"):
			gravity_scale = clampf(float(patch.gravity_scale), 0.0, 2.0)
			if _tuning_ready:
				_tuning["gravity_scale"] = gravity_scale
		if patch.has("use_alpha_curve"):
			main_use_curve = bool(patch.use_alpha_curve)
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			main_curve = sanitize_curve(patch.alpha_curve, main_curve)
			main_use_curve = bool(patch.get("use_alpha_curve", true))
		if patch.has("use_min_normal_dist"):
			main_use_min_nd = bool(patch.use_min_normal_dist)
		if patch.has("min_normal_dist"):
			main_min_nd = clampf(float(patch.min_normal_dist), -0.20, 0.05)
		if patch.has("use_max_normal_dist"):
			main_use_max_nd = bool(patch.use_max_normal_dist)
		if patch.has("max_normal_dist"):
			main_max_nd = clampf(float(patch.max_normal_dist), 0.0, 0.5)
		if patch.has("normal_stiffness"):
			main_normal_stiffness = clampf(float(patch.normal_stiffness), 0.0, 1.0)
		if patch.has("lateral_stiffness"):
			main_lateral_stiffness = clampf(float(patch.lateral_stiffness), 0.0, 1.0)
		if patch.has("iterations"):
			main_iterations = clampi(int(patch.iterations), 1, 6)
		if patch.has("substeps"):
			main_substeps = clampi(int(patch.substeps), 1, 4)
		if patch.has("slow_motion_factor"):
			main_slow_motion_factor = clampf(float(patch.slow_motion_factor), 0.05, 2.0)
		for ckey in Panels.SPRING_CURVE_KEYS:
			if patch.has(ckey) and patch[ckey] is Dictionary:
				main_spring_curves[ckey] = sanitize_spring_curve(patch[ckey], main_spring_curves[ckey])
		if patch.has("root_bones") and patch.root_bones is Array:
			var next_mrb := _sanitize_root_bones(patch.root_bones, main_available_root_bones, main_default_root_bones)
			if next_mrb != main_root_bones:
				main_root_bones = next_mrb
				main_root_bones_custom = not _same_string_set(next_mrb, main_default_root_bones)
				if main_root_bones_custom:
					var m_ids := _bone_names_to_ids(actor.bone_names, next_mrb)
					var m_br := _compute_sim_mesh_bone_roots(actor.sim_rest, actor.sim_indices, actor.sim_bones, actor.sim_weights, actor.bone_rest, m_ids, actor.sim_default_alpha, actor.sim_default_travel_cm, Paragon.FIXED_ALPHA_THRESHOLD)
					actor.sim_depth_t = m_br.depth_t
					main_custom_alpha = m_br.alpha
					main_custom_travel = m_br.travel
				else:
					actor.sim_depth_t = main_default_depth_t.duplicate()
					main_custom_alpha = PackedFloat32Array()
					main_custom_travel = PackedFloat32Array()
		var cfg: Dictionary = actor.sim_settings.duplicate(true)
		if patch.has("stiffness"): cfg.standardStiffness = clampf(float(patch.stiffness), 0.0, 1.0)
		if patch.has("stretch_stiffness"): cfg.stretchStiffness = clampf(float(patch.stretch_stiffness), 0.0, 1.0)
		if patch.has("allowed_stretch"): cfg.allowedStretch = clampf(float(patch.allowed_stretch), 0.0, 0.5)
		if patch.has("bend_stiffness"): cfg.bendStiffness = clampf(float(patch.bend_stiffness), 0.0, 1.0)
		if patch.has("damping"): cfg.damping = clampf(float(patch.damping), 0.0, 1.0)
		if patch.has("particle_friction"): cfg.particleFriction = clampf(float(patch.particle_friction), 0.0, 1.0)
		if patch.has("particle_radius"): cfg.particleRadius = clampf(float(patch.particle_radius), 0.0, 5.0)
		if patch.has("world_damp_loc"): cfg.worldDampingLocation = clampf(float(patch.world_damp_loc), 0.0, 1.0)
		if patch.has("world_damp_rot"): cfg.worldDampingRotation = clampf(float(patch.world_damp_rot), 0.0, 1.0)
		if patch.has("local_range_stiffness"): cfg.stiffness = clampf(float(patch.local_range_stiffness), 0.0, 1.0)
		cfg.enableStandard = main_enable_standard
		cfg.enableStretch = main_enable_stretch
		cfg.enableBend = main_enable_bend
		cfg.lateralStiffness = main_lateral_stiffness
		cfg.useMaxNormalDist = main_use_max_nd
		cfg.maxNormalDistCm = main_max_nd * 100.0
		cfg.standardCurve = (main_spring_curves.standard_curve as Dictionary).duplicate(true)
		cfg.stretchCurve = (main_spring_curves.stretch_curve as Dictionary).duplicate(true)
		cfg.bendCurve = (main_spring_curves.bend_curve as Dictionary).duplicate(true)
		var main_col_cv_p: Dictionary = main_spring_curves.get("collision_curve", Panels.DEFAULT_SPRING_CURVE)
		if (not main_enable_collision) or main_collision_active < 0.999 or not is_flat_spring_curve(main_col_cv_p) or actor.sim_settings.has("collisionMask"):
			cfg.collisionMask = _eval_collision_mask(actor.sim_depth_t, actor.sim_alpha, main_enable_collision, main_collision_active, main_col_cv_p)
		var range_scale := float(_tuning.get("local_range_scale", _tuning.get("travel_scale", 1.0)))
		if patch.has("local_range_scale"):
			range_scale = clampf(float(patch.local_range_scale), 0.2, 3.0)
		elif patch.has("travel_scale"):
			range_scale = clampf(float(patch.travel_scale), 0.2, 3.0)
		var computed := _compute_main_alpha_travel(actor, range_scale)
		var next_alpha: PackedFloat32Array = computed.alpha
		var next_travel: PackedFloat32Array = computed.travel
		if cfg != actor.sim_settings or next_travel != actor.sim_travel_cm or next_alpha != actor.sim_alpha:
			if int(computed.movable) <= 0:
				return false
			var prev_cfg: Dictionary = actor.sim_settings
			var prev_tr: PackedFloat32Array = actor.sim_travel_cm
			var prev_al: PackedFloat32Array = actor.sim_alpha
			actor.sim_settings = cfg
			actor.sim_travel_cm = next_travel
			actor.sim_alpha = next_alpha
			if not actor.reconfigure_cloak_alpha():
				actor.sim_settings = prev_cfg
				actor.sim_travel_cm = prev_tr
				actor.sim_alpha = prev_al
				return false
			_resume_reset = true
		if _tuning_ready:
			_tuning["stiffness"] = cfg.standardStiffness
			_tuning["stretch_stiffness"] = cfg.stretchStiffness
			_tuning["bend_stiffness"] = cfg.bendStiffness
			_tuning["damping"] = cfg.damping
			_tuning["particle_friction"] = cfg.particleFriction
			_tuning["local_range_scale"] = range_scale
			_tuning["travel_scale"] = range_scale
			_tuning["enable_standard"] = main_enable_standard
			_tuning["enable_stretch"] = main_enable_stretch
			_tuning["enable_bend"] = main_enable_bend
			_tuning["enable_local_range"] = main_enable_local_range
		return true
	if part_id == "straps":
		if actor.strap_chains.is_empty():
			return false
		if patch.has("enabled"):
			var was_s := straps_enabled
			straps_enabled = bool(patch.enabled)
			if straps_enabled and not was_s:
				_resume_reset = true
		if patch.has("wind_scale"):
			straps_wind_scale = clampf(float(patch.wind_scale), 0.0, 2.5)
		if patch.has("gravity_scale"):
			straps_gravity_scale = clampf(float(patch.gravity_scale), 0.0, 2.0)
		var rebuild_s := false
		if patch.has("enable_standard"): straps_enable_standard = bool(patch.enable_standard); rebuild_s = true
		if patch.has("enable_stretch"): straps_enable_stretch = bool(patch.enable_stretch); rebuild_s = true
		if patch.has("enable_bend"): straps_enable_bend = bool(patch.enable_bend); rebuild_s = true
		if patch.has("enable_local_range"): straps_enable_local_range = bool(patch.enable_local_range); rebuild_s = true
		if patch.has("enable_collision"): straps_enable_collision = bool(patch.enable_collision); rebuild_s = true
		if patch.has("collision_active"): straps_collision_active = clampf(float(patch.collision_active), 0.0, 1.0); rebuild_s = true
		for key in ["stiffness", "lateral_stiffness", "stretch_stiffness", "allowed_stretch", "bend_stiffness", "damping", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "local_range_scale", "local_range_stiffness", "use_min_normal_dist", "min_normal_dist", "use_max_normal_dist", "max_normal_dist", "normal_stiffness", "iterations", "substeps"]:
			if patch.has(key):
				straps_tuning[key] = patch[key] if key.begins_with("use_") else float(patch[key])
				rebuild_s = key not in ["use_min_normal_dist", "min_normal_dist", "normal_stiffness", "iterations", "substeps"]
		for ckey in Panels.SPRING_CURVE_KEYS:
			if patch.has(ckey) and patch[ckey] is Dictionary:
				straps_spring_curves[ckey] = sanitize_spring_curve(patch[ckey], straps_spring_curves[ckey])
				rebuild_s = true
		if patch.has("use_alpha_curve"):
			straps_use_curve = bool(patch.use_alpha_curve)
			rebuild_s = true
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			straps_curve = sanitize_curve(patch.alpha_curve, straps_curve)
			straps_use_curve = bool(patch.get("use_alpha_curve", true))
			rebuild_s = true
		if patch.has("root_bones") and patch.root_bones is Array:
			var next_srb := _sanitize_root_bones(patch.root_bones, straps_available_root_bones, straps_default_root_bones)
			if next_srb != straps_root_bones:
				straps_root_bones = next_srb
				rebuild_s = true
		if rebuild_s:
			if not _rebuild_straps():
				return false
			_resume_reset = true
		return true
	if part_id in ["armor", "tassel", "hair"] and armor:
		var gt: Dictionary = armor.group_tuning.get(part_id, Panels.default_group_params(part_id))
		var use_cv := bool(patch.get("use_alpha_curve", gt.get("use_alpha_curve", false)))
		var cv: Dictionary = gt.get("alpha_curve", DEFAULT_ALPHA_CURVE)
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			cv = patch.alpha_curve
			use_cv = bool(patch.get("use_alpha_curve", true))
		var ok := armor.set_group_tuning(part_id, patch, use_cv, cv)
		if ok:
			_resume_reset = true
		return ok
	return false

func set_part_alpha_curve(part_id: String, curve: Dictionary) -> bool:
	var target := (str(ten_parts[0].id) if (model is Ten and not ten_parts.is_empty()) else "main") if part_id == "all" else part_id
	return apply_part_tuning(target, {"alpha_curve": curve, "use_alpha_curve": true})

func reset_part(part_id: String) -> bool:
	if model is Ten:
		if part_id == "all":
			gravity_scale = 1.0
			radius_scale = 1.0
			if _tuning_ready:
				_tuning["enabled"] = true
				_tuning["enable_standard"] = true
				_tuning["enable_stretch"] = true
				_tuning["enable_bend"] = true
				_tuning["enable_local_range"] = true
				_tuning["gravity_scale"] = 1.0
				_tuning["radius_scale"] = 1.0
			var ok_all := true
			for tp in ten_parts:
				if not reset_part(str(tp.id)):
					ok_all = false
			if _tuning_ready:
				var td := get_tuning_defaults()
				for k in ["stiffness", "stretch_stiffness", "bend_stiffness", "damping", "particle_friction", "local_range_scale", "travel_scale", "gravity_scale", "radius_scale", "enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_local_range"]:
					if td.has(k):
						_tuning[k] = td[k]
			return ok_all
		var idx := -1
		for i in ten_parts.size():
			if str(ten_parts[i].id) == part_id:
				idx = i
				break
		if idx < 0:
			return false
		var tp: Dictionary = ten_parts[idx]
		var s_def: Dictionary = tp.default_settings
		tp.enabled = true
		tp.enable_standard = true
		tp.enable_stretch = true
		tp.enable_bend = true
		tp.enable_local_range = true
		tp.enable_collision = true
		tp.collision_active = 1.0
		tp.stiffness = float(s_def.get("standardStiffness", ViewerProfile.LIVE_TEN_FALLBACKS.standardStiffness))
		tp.lateral_stiffness = 1.0
		tp.stretch_stiffness = float(s_def.get("stretchStiffness", ViewerProfile.LIVE_TEN_FALLBACKS.stretchStiffness))
		tp.allowed_stretch = float(s_def.get("allowedStretch", ViewerProfile.LIVE_TEN_FALLBACKS.allowedStretch))
		tp.bend_stiffness = float(s_def.get("bendStiffness", ViewerProfile.LIVE_TEN_FALLBACKS.bendStiffness))
		tp.damping = float(s_def.get("damping", ViewerProfile.LIVE_TEN_FALLBACKS.damping))
		tp.particle_friction = float(s_def.get("particleFriction", ViewerProfile.LIVE_TEN_FALLBACKS.particleFriction))
		tp.particle_radius = float(s_def.get("particleRadius", ViewerProfile.LIVE_TEN_FALLBACKS.particleRadius))
		tp.world_damp_loc = float(s_def.get("worldDampingLocation", ViewerProfile.LIVE_TEN_FALLBACKS.worldDampingLocation))
		tp.world_damp_rot = float(s_def.get("worldDampingRotation", ViewerProfile.LIVE_TEN_FALLBACKS.worldDampingRotation))
		tp.local_range_scale = 1.0
		tp.local_range_stiffness = float(s_def.get("stiffness", ViewerProfile.LIVE_TEN_FALLBACKS.stiffness))
		tp.use_min_normal_dist = false
		tp.min_normal_dist = -0.04
		tp.use_max_normal_dist = false
		tp.max_normal_dist = 0.25
		tp.normal_stiffness = 1.0
		tp.iterations = 3
		tp.substeps = int(s_def.get("subSteps", ViewerProfile.LIVE_TEN_FALLBACKS.subSteps))
		tp.slow_motion_factor = 1.0
		tp.gravity_scale = 1.0
		tp.wind_scale = 1.0
		tp.use_alpha_curve = false
		tp.alpha_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
		for ckey in Panels.SPRING_CURVE_KEYS:
			tp[ckey] = Panels.DEFAULT_SPRING_CURVE.duplicate(true)
		tp.root_bones = (tp.default_root_bones as Array).duplicate()
		tp.root_bones_custom = false
		tp.depth_t = (tp.default_depth_t as PackedFloat32Array).duplicate()
		tp.custom_alpha = PackedFloat32Array()
		tp.custom_travel = PackedFloat32Array()
		var ok_t := _rebuild_ten_part(idx)
		return ok_t
	if not model is Paragon:
		return false
	var actor := model as Paragon
	if part_id == "all" or part_id == "main":
		var defs: Dictionary = actor.default_settings
		main_enabled = ViewerProfile.LIVE_DEFAULTS.enabled
		main_enable_standard = ViewerProfile.LIVE_DEFAULTS.enable_standard
		main_enable_stretch = ViewerProfile.LIVE_DEFAULTS.enable_stretch
		main_enable_bend = ViewerProfile.LIVE_DEFAULTS.enable_bend
		main_enable_local_range = ViewerProfile.LIVE_DEFAULTS.enable_local_range
		main_enable_collision = ViewerProfile.LIVE_DEFAULTS.enable_collision
		main_collision_active = ViewerProfile.LIVE_DEFAULTS.collision_active
		main_wind_scale = ViewerProfile.LIVE_DEFAULTS.wind_scale
		main_use_curve = ViewerProfile.LIVE_DEFAULTS.use_curve
		main_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
		main_use_max_nd = ViewerProfile.LIVE_DEFAULTS.use_max_nd
		main_max_nd = ViewerProfile.LIVE_DEFAULTS.max_nd
		main_use_min_nd = ViewerProfile.LIVE_DEFAULTS.use_min_nd
		main_min_nd = ViewerProfile.LIVE_DEFAULTS.min_nd
		main_normal_stiffness = ViewerProfile.LIVE_DEFAULTS.normal_stiffness
		main_lateral_stiffness = ViewerProfile.LIVE_DEFAULTS.lateral_stiffness
		main_iterations = ViewerProfile.LIVE_DEFAULTS.iterations
		main_substeps = ViewerProfile.LIVE_DEFAULTS.substeps
		main_slow_motion_factor = ViewerProfile.LIVE_DEFAULTS.slow_motion_factor
		main_spring_curves = _default_spring_curves()
		main_root_bones = main_default_root_bones.duplicate()
		main_root_bones_custom = false
		main_custom_alpha = PackedFloat32Array()
		main_custom_travel = PackedFloat32Array()
		actor.sim_depth_t = main_default_depth_t.duplicate()
		var ok_m := apply_part_tuning("main", {
			"enabled": true,
			"enable_standard": true,
			"enable_stretch": true,
			"enable_bend": true,
			"enable_local_range": true,
			"stiffness": defs.standardStiffness,
			"lateral_stiffness": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.lateral_stiffness,
			"stretch_stiffness": defs.stretchStiffness,
			"allowed_stretch": float(defs.get("allowedStretch", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.allowedStretch)),
			"bend_stiffness": defs.bendStiffness,
			"damping": defs.damping,
			"particle_friction": defs.particleFriction,
			"particle_radius": float(defs.get("particleRadius", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.particleRadius)),
			"world_damp_loc": float(defs.get("worldDampingLocation", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.worldDampingLocation)),
			"world_damp_rot": float(defs.get("worldDampingRotation", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.worldDampingRotation)),
			"local_range_scale": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.local_range_scale,
			"local_range_stiffness": float(defs.get("stiffness", ViewerProfile.LIVE_MAIN_TUNING_FALLBACKS.stiffness)),
			"use_min_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.use_min_normal_dist,
			"min_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.min_normal_dist,
			"use_max_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.use_max_normal_dist,
			"max_normal_dist": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.max_normal_dist,
			"normal_stiffness": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.normal_stiffness,
			"iterations": ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.iterations,
			"substeps": 1,
			"slow_motion_factor": 1.0,
			"wind_scale": 1.0,
			"use_alpha_curve": false,
		})
		if part_id == "all":
			gravity_scale = 1.0
			radius_scale = 1.0
			actor.collider_radius_scale = 1.0
			if _tuning_ready:
				_tuning["enabled"] = true
				_tuning["enable_standard"] = true
				_tuning["enable_stretch"] = true
				_tuning["enable_bend"] = true
				_tuning["enable_local_range"] = true
				_tuning["gravity_scale"] = 1.0
				_tuning["radius_scale"] = 1.0
			if not actor.strap_chains.is_empty():
				reset_part("straps")
			if armor:
				for kind in ["armor", "tassel", "hair"]:
					armor.reset_group(kind)
		_resume_reset = true
		return ok_m
	if part_id == "straps" and not actor.strap_chains.is_empty():
		straps_enabled = ViewerProfile.LIVE_DEFAULTS.enabled
		straps_enable_standard = ViewerProfile.LIVE_DEFAULTS.enable_standard
		straps_enable_stretch = ViewerProfile.LIVE_DEFAULTS.enable_stretch
		straps_enable_bend = ViewerProfile.LIVE_DEFAULTS.enable_bend
		straps_enable_local_range = ViewerProfile.LIVE_DEFAULTS.enable_local_range
		straps_enable_collision = ViewerProfile.LIVE_DEFAULTS.enable_collision
		straps_collision_active = ViewerProfile.LIVE_DEFAULTS.collision_active
		straps_wind_scale = ViewerProfile.LIVE_DEFAULTS.wind_scale
		straps_gravity_scale = gravity_scale
		straps_use_curve = ViewerProfile.LIVE_DEFAULTS.use_curve
		straps_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
		straps_spring_curves = _default_spring_curves()
		straps_root_bones = straps_default_root_bones.duplicate()
		var s0: Dictionary = strap_defaults[0].settings
		straps_tuning = {
			"stiffness": float(s0.get("standardStiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.standardStiffness)),
			"lateral_stiffness": 1.0,
			"stretch_stiffness": float(s0.get("stretchStiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.stretchStiffness)),
			"allowed_stretch": float(s0.get("allowedStretch", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.allowedStretch)),
			"bend_stiffness": float(s0.get("bendStiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.bendStiffness)),
			"damping": float(s0.get("damping", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.damping)),
			"particle_friction": float(s0.get("particleFriction", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.particleFriction)),
			"particle_radius": float(s0.get("particleRadius", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.particleRadius)),
			"world_damp_loc": float(s0.get("worldDampingLocation", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.worldDampingLocation)),
			"world_damp_rot": float(s0.get("worldDampingRotation", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.worldDampingRotation)),
			"local_range_scale": 1.0,
			"local_range_stiffness": float(s0.get("stiffness", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.stiffness)),
			"use_min_normal_dist": false,
			"min_normal_dist": -0.04,
			"use_max_normal_dist": false,
			"max_normal_dist": 0.25,
			"normal_stiffness": 1.0,
			"iterations": 3,
			"substeps": int(s0.get("subSteps", ViewerProfile.LIVE_STRAP_TUNING_FALLBACKS.subSteps)),
		}
		var ok_s := _rebuild_straps()
		_resume_reset = true
		return ok_s
	if part_id in ["armor", "tassel", "hair"] and armor:
		var ok_a := armor.reset_group(part_id)
		_resume_reset = true
		return ok_a
	return false

func _wind_at(time: float) -> Vector3:
	var az := deg_to_rad(float(_tuning.wind_azimuth_deg))
	var el := deg_to_rad(float(_tuning.wind_elevation_deg))
	var phase := time * float(_tuning.wind_freq)
	var gust := float(_tuning.wind_gust)
	var pulse := maxf(0.0, 0.72 + gust * (0.72 * sin(phase) + 0.28 * cos(phase * 2.21)))
	var direction := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el))
	return direction * float(_tuning.wind_strength) * 9.2 * pulse

static func _xf_shapes(shapes: Array, xf: Transform3D) -> Array:
	if xf == Transform3D.IDENTITY:
		return shapes
	var out: Array = []
	out.resize(shapes.size())
	for i in shapes.size():
		var sh: Array = shapes[i]
		out[i] = [xf * (sh[0] as Vector3), xf * (sh[1] as Vector3), sh[2], sh[3]]
	return out

static func _same_string_set(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for x in a:
		if not b.has(x):
			return false
	return true

static func _sanitize_root_bones(raw: Array, available: Array, defaults: Array) -> Array:
	var valid := {}
	for opt in available:
		valid[str(opt.id)] = true
	var out: Array = []
	for bv in raw:
		var bn := str(bv)
		if valid.has(bn) and not out.has(bn):
			out.append(bn)
	if out.is_empty():
		return defaults.duplicate()
	return out

static func _bone_names_to_ids(names: PackedStringArray, selected: Array) -> PackedInt32Array:
	var ids := PackedInt32Array()
	for bn in selected:
		var idx := names.find(str(bn))
		if idx >= 0 and not ids.has(idx):
			ids.append(idx)
	return ids

static func _build_chain_root_bone_options(names: PackedStringArray, rests: PackedVector3Array, chains: Array) -> Dictionary:
	var available: Array = []
	var defaults: Array = []
	var seen := {}
	var max_len := 0
	for ch_v in chains:
		max_len = maxi(max_len, (ch_v as PackedInt32Array).size())
	for depth in range(maxi(0, max_len - 1)):
		for ch_v in chains:
			var ids: PackedInt32Array = ch_v
			if depth >= ids.size() - 1:
				continue
			var bi := ids[depth]
			if bi < 0 or bi >= names.size():
				continue
			var bn := names[bi]
			if seen.has(bn):
				continue
			seen[bn] = true
			var ry := rests[bi].y if bi < rests.size() else 0.0
			available.append({"id": bn, "label": bn, "depth": depth, "y": snappedf(ry, 0.001), "is_default": depth == 0})
			if depth == 0:
				defaults.append(bn)
	return {"available": available, "defaults": defaults}

static func _build_mesh_root_bone_options(names: PackedStringArray, rests: PackedVector3Array, joints: PackedInt32Array, weights: PackedFloat32Array, alpha: PackedFloat32Array, fixed_thresh: float, fallback_names: Array = []) -> Dictionary:
	var used := {}
	var used_fixed := {}
	var v_cnt := alpha.size()
	for i in v_cnt:
		for k in 4:
			var idx := i * 4 + k
			if idx >= weights.size() or idx >= joints.size():
				break
			if weights[idx] > 0.05:
				var bi := joints[idx]
				if bi >= 0 and bi < names.size():
					used[bi] = true
					if alpha[i] <= fixed_thresh:
						used_fixed[bi] = true
	if used.size() < 2:
		for fb in fallback_names:
			var fbi := names.find(str(fb))
			if fbi >= 0:
				used[fbi] = true
	var b_ids: Array = used.keys()
	b_ids.sort_custom(func(a, b) -> bool:
		var ya := rests[int(a)].y if int(a) < rests.size() else 0.0
		var yb := rests[int(b)].y if int(b) < rests.size() else 0.0
		if not is_equal_approx(ya, yb):
			return ya > yb
		return int(a) < int(b)
	)
	var defaults: Array = []
	for bi_v in b_ids:
		if used_fixed.has(bi_v):
			defaults.append(names[int(bi_v)])
	if defaults.is_empty() and not b_ids.is_empty():
		defaults.append(names[int(b_ids[0])])
	var available: Array = []
	for d in b_ids.size():
		var bi := int(b_ids[d])
		var bn := names[bi]
		var ry := rests[bi].y if bi < rests.size() else 0.0
		available.append({"id": bn, "label": bn, "depth": d, "y": snappedf(ry, 0.001), "is_default": defaults.has(bn)})
	return {"available": available, "defaults": defaults}

static func _compute_sim_mesh_bone_roots(verts: PackedVector3Array, indices: PackedInt32Array, joints: PackedInt32Array, weights: PackedFloat32Array, bone_rest: PackedVector3Array, root_bone_ids: PackedInt32Array, def_alpha: PackedFloat32Array, def_travel: PackedFloat32Array, _fixed_thresh: float) -> Dictionary:
	var n := verts.size()
	var depth_t := PackedFloat32Array()
	depth_t.resize(n)
	var alpha := PackedFloat32Array()
	alpha.resize(n)
	var travel := PackedFloat32Array()
	travel.resize(n)
	if n == 0 or root_bone_ids.is_empty():
		return {"depth_t": depth_t, "alpha": def_alpha.duplicate(), "travel": def_travel.duplicate()}
	var min_y := INF
	var max_y := -INF
	for v in verts:
		min_y = minf(min_y, v.y)
		max_y = maxf(max_y, v.y)
	var movable_cnt := 0
	for i in n:
		var p := verts[i]
		var best_score := INF
		var best_by := bone_rest[root_bone_ids[0]].y
		for bi in root_bone_ids:
			var bp := bone_rest[bi]
			var dx := p.x - bp.x
			var dy := p.y - bp.y
			var dz := p.z - bp.z
			var score := dx * dx + dz * dz + 0.25 * dy * dy
			var skinned := false
			for k in 4:
				var ji := i * 4 + k
				if ji < joints.size() and ji < weights.size() and joints[ji] == bi and weights[ji] > 0.05:
					skinned = true
					break
			if skinned:
				score *= 0.35
			if score < best_score:
				best_score = score
				best_by = bp.y
		var anchor_y := clampf(best_by, min_y + 0.03, max_y - 0.012)
		if p.y >= anchor_y - 0.008:
			depth_t[i] = 0.0
			alpha[i] = 0.0
			travel[i] = 0.0
		else:
			var dt_i := clampf((anchor_y - p.y) / maxf(anchor_y - min_y, 0.01), 0.0, 1.0)
			depth_t[i] = dt_i
			alpha[i] = clampf(dt_i / 0.35, 0.12, 1.0)
			travel[i] = maxf(def_travel[i] if i < def_travel.size() else 0.0, 38.0 * dt_i)
			movable_cnt += 1
	# Safety guard: ensure at least the lowest 20% by Y are movable if every vertex got pinned.
	if movable_cnt == 0:
		var cutoff_y := lerpf(min_y, max_y, 0.20)
		for i in n:
			if verts[i].y <= cutoff_y:
				var dt_f := clampf((cutoff_y - verts[i].y) / maxf(cutoff_y - min_y, 0.01), 0.1, 1.0)
				depth_t[i] = dt_f
				alpha[i] = clampf(dt_f, 0.25, 1.0)
				travel[i] = maxf(def_travel[i] if i < def_travel.size() else 0.0, 24.0 * dt_f)
	# Connected-island safety guard: every island with movable vertices must have >= 1 pinned root vertex.
	var adj: Array[Array] = []
	adj.resize(n)
	for i in n:
		adj[i] = []
	for k in range(0, indices.size() - 2, 3):
		var a := indices[k]
		var b := indices[k + 1]
		var c := indices[k + 2]
		if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= n:
			continue
		adj[a].append(b); adj[a].append(c)
		adj[b].append(a); adj[b].append(c)
		adj[c].append(a); adj[c].append(b)
	var seen := {}
	for s in n:
		if seen.has(s):
			continue
		var q := [s]
		seen[s] = true
		var cur := 0
		var has_pin := false
		var has_mov := false
		var top_idx := s
		var top_y := verts[s].y
		while cur < q.size():
			var u: int = q[cur]
			cur += 1
			if alpha[u] <= 0.04 or travel[u] <= 0.0:
				has_pin = true
			else:
				has_mov = true
			if verts[u].y > top_y:
				top_y = verts[u].y
				top_idx = u
			for nb in adj[u]:
				if not seen.has(nb):
					seen[nb] = true
					q.append(nb)
		if has_mov and not has_pin:
			alpha[top_idx] = 0.0
			travel[top_idx] = 0.0
			depth_t[top_idx] = 0.0
	return {"depth_t": depth_t, "alpha": alpha, "travel": travel}

const TEN_BONE_PARENTS := {
	"UpperTorso01": "LowerTorso",
	"UpperTorso02": "UpperTorso01",
	"Head": "UpperTorso02",
	"LeftUpperArm": "UpperTorso02",
	"LeftLowerArm": "LeftUpperArm",
	"LeftHand": "LeftLowerArm",
	"RightUpperArm": "UpperTorso02",
	"RightLowerArm": "RightUpperArm",
	"RightHand": "RightLowerArm",
	"LeftUpperLeg": "LowerTorso",
	"LeftLowerLeg": "LeftUpperLeg",
	"LeftFoot": "LeftLowerLeg",
	"RightUpperLeg": "LowerTorso",
	"RightLowerLeg": "RightUpperLeg",
	"RightFoot": "RightLowerLeg",
}

func get_body_skeleton_lines() -> PackedVector3Array:
	var out := PackedVector3Array()
	if model is Paragon:
		var actor := model as Paragon
		var skip_idx := {}
		for bd in actor.cloak_bone_defs:
			if bd is Dictionary and bd.has("boneIndex"):
				skip_idx[int(bd.boneIndex)] = true
		var n := mini(actor.bone_names.size(), mini(actor.bone_parents.size(), actor.skin_xforms.size()))
		for i in n:
			if skip_idx.has(i):
				continue
			var p := int(actor.bone_parents[i])
			if p < 0 or p >= n or skip_idx.has(p):
				continue
			var nm := str(actor.bone_names[i]).to_lower()
			var pnm := str(actor.bone_names[p]).to_lower()
			if pnm == "root" or nm.begins_with("ik_") or nm.begins_with("vb_") or nm.begins_with("ez") or nm.begins_with("cape_") or nm.begins_with("cloak_") or nm.begins_with("hair_") or nm.begins_with("tassel_"):
				continue
			var pa := actor.skin_xforms[p] * actor.bone_rest[p]
			var pb := actor.skin_xforms[i] * actor.bone_rest[i]
			if pa.is_finite() and pb.is_finite() and pa.distance_squared_to(pb) > 1e-6:
				out.append(pa)
				out.append(pb)
		return out
	if model is Ten:
		var ten := model as Ten
		if _last_ten_skin.is_empty():
			return out
		for child_name in TEN_BONE_PARENTS:
			var parent_name: String = TEN_BONE_PARENTS[child_name]
			var ci := ten.bones.find(child_name)
			var pi := ten.bones.find(parent_name)
			if ci >= 0 and pi >= 0 and ci < _last_ten_skin.size() and pi < _last_ten_skin.size():
				var pa := _last_ten_skin[pi] * ten.rest[pi]
				var pb := _last_ten_skin[ci] * ten.rest[ci]
				if pa.is_finite() and pb.is_finite():
					out.append(pa)
					out.append(pb)
	return out

func get_active_root_bone_positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	if model is Paragon:
		var actor := model as Paragon
		if selected_part == "all" or selected_part == "main":
			for bn in main_root_bones:
				var bi := actor.bone_names.find(str(bn))
				if bi >= 0 and bi < actor.skin_xforms.size():
					out.append(actor.skin_xforms[bi] * actor.bone_rest[bi])
		if selected_part == "all" or selected_part == "straps":
			for bn in straps_root_bones:
				var bi := actor.bone_names.find(str(bn))
				if bi >= 0 and bi < actor.skin_xforms.size():
					out.append(actor.skin_xforms[bi] * actor.bone_rest[bi])
		if armor and (selected_part == "all" or selected_part in ["armor", "tassel", "hair"]):
			out.append_array(armor.get_root_bone_positions(selected_part))
		return out
	if model is Ten:
		var ten := model as Ten
		if _last_ten_skin.is_empty():
			return out
		for tp in ten_parts:
			if selected_part != "all" and str(tp.id) != selected_part:
				continue
			for bn in tp.root_bones:
				var bi := ten.bones.find(str(bn))
				if bi >= 0 and bi < _last_ten_skin.size():
					out.append(_last_ten_skin[bi] * ten.rest[bi])
	return out

func set_stage_transform(yaw_rad: float, jump_height: float) -> void:
	stage_yaw = yaw_rad
	stage_jump_y = jump_height
	if model is Paragon:
		var actor := model as Paragon
		actor.stage_yaw = yaw_rad
		actor.stage_jump_y = jump_height
		actor.stage_xf = Transform3D(Basis(Vector3.UP, yaw_rad), Vector3(0.0, jump_height, 0.0))

func step_stage_only(clip: int, frame: int) -> Dictionary:
	if _patch_contact:
		_patch_contact.begin_frame(clip, frame, true)
	if model is Paragon:
		if _tuning_ready:
			wind = _wind_at(frame * DT)
		if not bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)):
			return _skin_only_frame(clip, frame)
		var step_reset := _resume_reset
		if not main_enabled:
			var sample_off := _skin_only_frame(clip, frame)
			if armor:
				if not armor.step(model, wind, 1.0 if _tuning_ready else gravity_scale, step_reset):
					return {}
				map_sample(sample_off)
			_resume_reset = false
			return sample_off
		model.cloak_cloth.acceleration = _gravity[0] * gravity_scale + wind * main_wind_scale
		for i in model.strap_chains.size():
			model.strap_chains[i].cloth.acceleration = _gravity[i+1] * straps_gravity_scale + wind * straps_wind_scale
		var key: String = motion_keys(model)[clip]
		if not model.step(key, frame * DT, DT * main_slow_motion_factor, step_reset, straps_enabled, Paragon.MODE_SIM_ONLY):
			return {}
		var sample := {"sim": model.sim_points, "us": (model.main_ns + model.rails_ns) * 0.001 if not step_reset else 0.0}
		if armor:
			if not armor.step(model, wind, 1.0 if _tuning_ready else gravity_scale, step_reset):
				return {}
			sample.us += armor.solve_us
		map_sample(sample)
		_resume_reset = false
		return sample
	if model is Ten:
		if _tuning_ready:
			wind = _wind_at(frame * DT)
		var f_idx: int = Ten.CLIPS[clip] + frame
		if model.parts[0].has("motion"):
			var force := Vector3(wind.x, -wind.z, wind.y)
			for i in model.parts.size():
				var g := _gravity[i] * gravity_scale + force
				model.parts[i].cloth.settings.constraintProfile.gravity = [g.x, g.y, g.z]
			_resume_reset = false
			return ten_frame(model, f_idx, false)
		var res := _step_ten_direct(f_idx, _resume_reset, true)
		_resume_reset = false
		return res
	return {}

func trigger_jump(velocity := JUMP_VELOCITY) -> void:
	jump_y = 0.0
	jump_vy = clampf(float(velocity), float(ViewerProfile.LIVE_JUMP.min_velocity), float(ViewerProfile.LIVE_JUMP.max_velocity))
	jump_active = true

func advance_jump(dt: float) -> void:
	if not jump_active:
		return
	var tick := clampf(dt, 0.0, 0.1)
	jump_y += jump_vy * tick - 0.5 * JUMP_GRAVITY * tick * tick
	jump_vy -= JUMP_GRAVITY * tick
	if jump_y <= 0.0:
		jump_y = 0.0
		jump_vy = 0.0
		jump_active = false

static func motion_keys(actor: Paragon) -> Array:
	return actor.motion.names if actor.motion is Paragon.HeroMotion else ODA_KEYS

static func lengths(actor: RefCounted) -> Array:
	if actor is Paragon and actor.motion is Paragon.HeroMotion:
		return actor.motion.names.map(func(key): return int(actor.motion.clips[key].frames))
	return [240, 240, 180]

func step(clip: int, frame: int, reset: bool) -> Dictionary:
	if _patch_contact:
		_patch_contact.begin_frame(clip, frame, reset or _resume_reset)
	if model is Paragon:
		if _tuning_ready:
			wind = _wind_at(frame * DT)
		if not bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled)):
			return _skin_only_frame(clip, frame)
		var step_reset := reset or _resume_reset
		if not main_enabled:
			var sample_off := _skin_only_frame(clip, frame)
			if armor:
				if not armor.step(model, wind, 1.0 if _tuning_ready else gravity_scale, step_reset):
					return {}
				if not step_reset:
					sample_off.us += armor.solve_us
				map_sample(sample_off)
			_resume_reset = false
			return sample_off
		model.cloak_cloth.acceleration = _gravity[0] * gravity_scale + wind * main_wind_scale
		for i in model.strap_chains.size():
			model.strap_chains[i].cloth.acceleration = _gravity[i+1] * straps_gravity_scale + wind * straps_wind_scale
		var key: String = motion_keys(model)[clip]
		if not model.step(key, frame * DT, DT * main_slow_motion_factor, step_reset, straps_enabled, Paragon.MODE_SIM_ONLY):
			return {}
		var sample := {"sim":model.sim_points, "us":(model.main_ns + model.rails_ns)*0.001 if not step_reset else 0.0}
		if armor:
			if not armor.step(model, wind, 1.0 if _tuning_ready else gravity_scale, step_reset):
				return {}
			if not step_reset:
				sample.us += armor.solve_us
		map_sample(sample)
		_resume_reset = false
		return sample
	if model is Ten:
		if _tuning_ready:
			wind = _wind_at(frame * DT)
		var step_reset := reset or _resume_reset
		var f_idx: int = Ten.CLIPS[clip] + frame
		if model.parts[0].has("motion"):
			# TEN source clips use Z-up. The rendered avatar and controls use Y-up.
			var force := Vector3(wind.x, -wind.z, wind.y)
			for i in model.parts.size():
				var g := _gravity[i] * gravity_scale + force
				model.parts[i].cloth.settings.constraintProfile.gravity = [g.x, g.y, g.z]
			_resume_reset = false
			return ten_frame(model, f_idx, step_reset)
		var res := _step_ten_direct(f_idx, step_reset)
		_resume_reset = false
		return res
	return {}

func _step_ten_direct(index: int, reset: bool, allow_same_frame := false) -> Dictionary:
	var ten := model as Ten
	if index < 0 or index >= ten.poses.size():
		return {}
	var row: Array = ten.poses[index]
	var skin: Array[Transform3D] = []
	var world := {}
	for i in ten.bones.size():
		var k := i * 7
		var q := Quaternion(row[k + 3], row[k + 4], row[k + 5], row[k + 6]).normalized()
		var xf := Transform3D(Basis(q), Vector3(row[k], row[k + 1], row[k + 2]))
		skin.append(xf)
		world[ten.bones[i]] = Transform3D(xf.basis, xf * ten.rest[i])
	_last_ten_skin = skin
	ten.root = world.LowerTorso
	var do_reset := reset or (not allow_same_frame and (ten.previous + 1 != index or index in Ten.CLIPS))
	var all_on := bool(_tuning.get("enabled", ViewerProfile.LIVE_DEFAULTS.enabled))
	var sxf := Transform3D(Basis(Vector3.UP, stage_yaw), Vector3(0.0, stage_jump_y, 0.0))
	var use_stage := not is_zero_approx(stage_yaw) or not is_zero_approx(stage_jump_y)
	var sxf_inv := sxf.affine_inverse() if use_stage else Transform3D.IDENTITY
	var cloth := []
	var part_sim_pts: Array = []
	var particle_targets := []
	var deferred := {}
	var defer_surface := bone_mode and ten_skin != null and bone_count > 0
	var part_enabled: Array[bool] = []
	var sim := PackedVector3Array()
	ten_active_shapes.clear()
	ten_debug_panels.clear()
	ten_sim_alpha = PackedFloat32Array()
	ten_sim_depth_t = PackedFloat32Array()
	ten_sim_part_idx = PackedInt32Array()
	var t0 := Time.get_ticks_usec()
	for i in ten.parts.size():
		var part: Dictionary = ten.parts[i]
		var tp: Dictionary = ten_parts[i]
		var targets := PackedVector3Array()
		if not (defer_surface and part.has("proxy")):
			targets = Binding.skin(part.vertices, part.joints, part.weights, skin)
			if targets.is_empty():
				return {}
		part.targets = targets
		particle_targets.append(targets)
		var shapes := Binding.colliders(part.settings if part.has("settings") else part.cloth.settings, world)
		if not is_equal_approx(radius_scale, 1.0):
			for sh in shapes:
				sh[2] = float(sh[2]) * radius_scale
				sh[3] = float(sh[3]) * radius_scale
		ten_active_shapes.append_array(shapes)
		var shapes_w := _xf_shapes(shapes, sxf) if use_stage else shapes.duplicate()
		var part_on := all_on and bool(tp.enabled)
		var accel := _gravity[i] * float(tp.gravity_scale) + wind * float(tp.wind_scale)
		if part.has("ribbons"):
			var palette := skin.duplicate()
			for rib in part.ribbons:
				palette.resize(palette.size() + rib.ids.size())
			var head_idx := ten.bones.find("Head")
			var head_w := sxf * skin[head_idx] if use_stage else skin[head_idx]
			for r_i in part.ribbons.size():
				var rib = part.ribbons[r_i]
				var ra: PackedFloat32Array = tp.ribbon_alphas[r_i]
				if part_on:
					rib.cloth.acceleration = accel
					if not rib.cloth.set_ground_plane(ground_plane_enabled, ground_plane_y): return {}
					if not rib.apply(head_w, palette, shapes_w, do_reset):
						return {}
					if use_stage:
						for bi in rib.ids:
							palette[bi] = sxf_inv * palette[bi]
				else:
					for bi in rib.ids.size():
						palette[rib.ids[bi]] = skin[head_idx]
					rib.cloth.points = head_w * rib.rest
				var pts_r: PackedVector3Array = sxf_inv * rib.cloth.points if use_stage else rib.cloth.points
				sim.append_array(pts_r)
				ten_sim_alpha.append_array(ra)
				var r_rows := maxi(1, int(rib.centers.size()))
				for ri in r_rows:
					var tr := float(ri) / float(maxi(r_rows - 1, 1))
					ten_sim_depth_t.append_array([tr, tr, tr])
					ten_sim_part_idx.append_array([i, i, i])
				ten_debug_panels.append({"points": pts_r, "mask": ra, "part_idx": i, "skip_solid": true})
			if part_on:
				part.points = Binding.skin(part.vertices, part.kp_joints, part.kp_weights, palette)
				if part.points.is_empty():
					return {}
			else:
				part.points = targets
		else:
			var has_prof: bool = part.cloth.settings.has("constraintProfile")
			var frame_w: Transform3D = ten.root
			if use_stage:
				if has_prof:
					var loc_d := float(tp.world_damp_loc)
					if bool(tp.get("use_blend_translation", false)):
						loc_d = clampf(loc_d, float(tp.get("min_translation_blend", 0.0)), float(tp.get("max_translation_blend", 1.0)))
					var damp_xf := Transform3D(Basis(Vector3.UP, stage_yaw * float(tp.world_damp_rot)), Vector3(0.0, stage_jump_y * loc_d, 0.0))
					frame_w = damp_xf * ten.root
				else:
					frame_w = sxf * ten.root
			if part.has("proxy"):
				var p_mesh: Dictionary = part.proxy
				var goals: PackedVector3Array = part.cloth.solver.skin_proxy(p_mesh.vertices, p_mesh.joints, p_mesh.weights, skin)
				if goals.is_empty():
					return {}
				particle_targets[i] = goals
				var goals_w := sxf * goals if use_stage else goals
				var targets_w := sxf * targets if use_stage else targets
				if part_on:
					if not part.cloth.set_ground_plane(ground_plane_enabled, ground_plane_y): return {}
					part.cloth.acceleration = accel
					var dt_ten_p := DT * clampf(float(tp.get("slow_motion_factor", 1.0)), 0.05, 2.0)
					if not part.cloth.step(goals_w, frame_w, shapes_w, dt_ten_p, do_reset):
						return {}
					if defer_surface:
						deferred[i] = true
					else:
						part.points = _proxy_surface(part, targets_w, sxf_inv, use_stage)
						if part.points.size() != targets.size():
							return {}
				else:
					if defer_surface:
						deferred[i] = false
					part.points = targets
					part.cloth.points = goals_w
				part_sim_pts.append(sxf_inv * part.cloth.points if use_stage else part.cloth.points)
				sim.append_array(part_sim_pts[-1])
				ten_sim_alpha.append_array(p_mesh.alpha)
				var dt_p: PackedFloat32Array = tp.depth_t
				ten_sim_depth_t.append_array(dt_p)
				for _di in dt_p.size():
					ten_sim_part_idx.append(i)
			else:
				var targets_m_w := sxf * targets if use_stage else targets
				if part_on:
					if not part.cloth.set_ground_plane(ground_plane_enabled, ground_plane_y): return {}
					part.cloth.acceleration = accel
					var dt_ten_m := DT * clampf(float(tp.get("slow_motion_factor", 1.0)), 0.05, 2.0)
					if not part.cloth.step(targets_m_w, frame_w, shapes_w, dt_ten_m, do_reset):
						return {}
					part.points = sxf_inv * part.cloth.points if use_stage else part.cloth.points
				else:
					part.points = targets
					part.cloth.points = targets_m_w
				sim.append_array(part.points)
				ten_sim_alpha.append_array(part.alpha)
				var dt_m: PackedFloat32Array = tp.depth_t
				ten_sim_depth_t.append_array(dt_m)
				for _di in dt_m.size():
					ten_sim_part_idx.append(i)
		if not part.has("proxy"):
			part_sim_pts.append(PackedVector3Array() if part.has("ribbons") else part.points)
		part_enabled.append(part_on)
		cloth.append(part.points)
	var us := 0.0 if do_reset else float(Time.get_ticks_usec() - t0)
	ten.previous = index
	var sample := {"skin": skin, "body_skin": skin.duplicate(), "cloth": cloth, "surface_cloth": cloth.duplicate(), "sim": sim, "part_sim": part_sim_pts, "particle_targets": particle_targets, "part_enabled": part_enabled, "us": us}
	if not deferred.is_empty():
		sample.deferred = deferred
		sample.stage = sxf if use_stage else Transform3D.IDENTITY
	map_sample(sample)
	return sample

static func _proxy_surface(part: Dictionary, targets_w: PackedVector3Array, sxf_inv: Transform3D, use_stage: bool) -> PackedVector3Array:
	var tr_pts: PackedVector3Array = part.cloth.solver.transfer(targets_w)
	return sxf_inv * tr_pts if use_stage else tr_pts

# Only the current live sample can switch back to surface without advancing.
func _restore_surface(sample: Dictionary) -> void:
	var stage: Transform3D = sample.stage
	var moved := stage != Transform3D.IDENTITY
	for i in sample.deferred:
		var part: Dictionary = model.parts[i]
		var t := Binding.skin(part.vertices, part.joints, part.weights, sample.body_skin)
		if sample.deferred[i]:
			t = _proxy_surface(part, stage * t if moved else t, stage.affine_inverse(), moved)
		sample.surface_cloth[i] = t
	sample.erase("deferred")

func _skin_only_frame(clip: int, frame: int) -> Dictionary:
	var actor := model as Paragon
	var key: String = motion_keys(actor)[clip]
	actor._build_skeleton_pose(key, frame * DT)
	actor.active_shapes = actor._build_colliders()
	var sim := Binding.skin(actor.sim_rest, actor.sim_bones, actor.sim_weights, actor.skin_xforms)
	if sim.size() != actor.sim_rest.size():
		return {}
	actor.sim_targets = sim
	actor.sim_points = sim.duplicate()
	actor.cloak_targets = actor._transfer_sim_to_render(sim)
	actor.cloak_points = actor.cloak_targets.duplicate()
	actor.cloak_target_normals = actor.compute_normals(actor.cloak_targets, actor.cloak_section.indices)
	actor.cloak_normals = actor.cloak_target_normals.duplicate()
	actor.main_ns = 0
	actor.rails_ns = 0
	if armor:
		armor.skin = actor.skin_xforms.duplicate()
		for i in Panels.HAIR_BONES:
			armor.skin.append(armor.skin[armor.head])
	var sample := {"sim":actor.sim_points, "us":0.0}
	map_sample(sample)
	return sample

# Mapping changes never advance the solver, reset a clip or modify the input pose.
func map_sample(sample: Dictionary) -> void:
	if sample.is_empty():
		return
	if model is Ten and ten_skin != null:
		var t_start := Time.get_ticks_usec()
		if bone_mode and bone_count > 0 and sample.has("body_skin") and sample.has("part_sim"):
			var lims: Array[float] = []
			for tp in ten_parts:
				lims.append(float(tp.get("limit_angle", 180.0)))
			sample.skin = ten_skin.solve_palette(sample.body_skin, sample.part_sim, sample.part_enabled, lims, sample.get("particle_targets", []))
			sample.cloth = []
		else:
			if sample.has("body_skin"):
				sample.skin = (sample.body_skin as Array).duplicate()
			if sample.has("deferred"):
				_restore_surface(sample)
			if sample.has("surface_cloth"):
				sample.cloth = (sample.surface_cloth as Array).duplicate()
		sample.map_us = Time.get_ticks_usec() - t_start
		return
	if not model is Paragon:
		return
	var actor := model as Paragon
	var start := Time.get_ticks_usec()
	if not bone_mode or bone_count == 0:
		sample.skin = armor.skin.duplicate() if armor else actor.skin_xforms.duplicate()
		sample.cloth = [actor._transfer_sim_to_render(sample.sim)]
	else:
		sample.cloth = []
		if cape:
			var palette := actor.skin_xforms.duplicate()
			cape.append_pose(palette, sample.sim)
			sample.skin = palette
		elif waist:
			var palette := armor.skin.duplicate()
			waist.append_pose(palette, sample.sim)
			if _patch_contact and _patch_contact_active() and palette.size() == waist._base + bone_count:
				_patch_contact.apply(palette, waist.rest, actor, false)
			sample.skin = palette
		elif gideon_skin:
			var palette := actor.skin_xforms.duplicate()
			gideon_skin.append_pose(palette, sample.sim)
			sample.skin = palette
		elif countess_hair:
			var palette := actor.skin_xforms.duplicate()
			countess_hair.append_pose(palette, sample.sim)
			if _patch_contact and _patch_contact_active() and palette.size() == countess_hair._base + bone_count:
				_patch_contact.apply(palette, countess_hair.rest, actor, true)
			sample.skin = palette
		else:
			actor._solve_cloak_bones()
			sample.skin = actor.skin_xforms.duplicate()
			for k in actor.cloak_bone_defs.size():
				var index: int = actor.cloak_bone_defs[k].boneIndex
				actor.world_pos[index] = actor.cloak_bone_anim_pos[k]
				actor.world_rot[index] = actor.cloak_bone_anim_rot[k]
				actor.skin_xforms[index] = actor._cloak_bone_anim_skin[k]
	sample.map_us = Time.get_ticks_usec() - start

static func paragon_frame(model: Paragon, clip: String, f: int, reset: bool) -> Dictionary:
	if not model.step(clip, f*DT, DT, reset, true, Paragon.MODE_SURFACE):
		return {}
	return {
		"skin": model.skin_xforms.duplicate(), "cloth": [model.cloak_points],
		"sim": model.sim_points, "us": (model.main_ns + model.rails_ns)*0.001 if not reset else 0.0,
	}

static func ten_frame(model: Ten, f: int, reset: bool) -> Dictionary:
	if not model.sample(f, reset, true):
		return {}
	var row: Array = model.poses[f]
	var skin: Array[Transform3D] = []
	for k in range(0, row.size(), 7):
		var q := Quaternion(row[k+3], row[k+4], row[k+5], row[k+6]).normalized()
		skin.append(Transform3D(Basis(q), Vector3(row[k], row[k+1], row[k+2])))
	var sim := PackedVector3Array()
	var cloth := []
	var ns := 0
	for part in model.parts:
		if part.kind == "body":
			continue
		ns += part.cloth.solver.read_ns()
		cloth.append(part.points)
		# The source clips use Z-up. Apply just the displacement, as in
		# transfer_clip(), to the Y-up skinned proxy in display coordinates.
		var p: Dictionary = part.proxy
		var world: PackedVector3Array = part.cloth.solver.skin_proxy(p.vertices, p.joints, p.weights, skin)
		if world.size() != part.cloth.points.size():
			return {}
		var motion = part.motion
		motion.stream.seek(f*motion.stride)
		var goals: PackedVector3Array = motion.stream.get_data(world.size()*12)[1].to_vector3_array()
		for i in world.size():
			var d: Vector3 = part.cloth.points[i] - goals[i]
			world[i] += Vector3(d.x, d.z, -d.y)
		sim.append_array(world)
	return {"skin": skin, "cloth": cloth, "sim": sim, "us": 0.0 if reset else ns*0.001}
