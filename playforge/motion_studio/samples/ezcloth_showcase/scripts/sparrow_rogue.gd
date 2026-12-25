extends RefCounted

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
const OdaMotion = preload("res://core/oda_motion.gd")

const MODE_SURFACE := 0
const MODE_BONE := 1
const MODE_BOTH := 2
const MODE_SIM_ONLY := 3 # Web playback can remap the same solved particles while paused.

const SIM_PHASE_P_PROJECT := 0
const SIM_PHASE_P_SPRINGS := 1
const SIM_XPBD_SOFT := 2

const SIM_METHOD_LABELS := [
	"Phase P + Project (Default)",
	"Phase P Pure Springs",
	"XPBD Soft",
]

const CLOAK_BONE_LIMIT_ANGLE := 85.0
const FIXED_ALPHA_THRESHOLD := 10.0 / 255.0

const COLLIDABLE_GROUP_ORDER := [
	"torso",
	"head",
	"upper_arm",
	"lower_arm",
	"upper_leg",
	"lower_leg",
	"floor",
]

const ALPHA_PRESETS := [
	{"label": "Default (Soft Flow)", "pin_end": 0.10, "mid_t": 0.34, "mid_alpha": 0.58, "free_start": 0.56, "max_alpha": 0.80},
	{"label": "Ultra Soft / Flowing", "pin_end": 0.10, "mid_t": 0.22, "mid_alpha": 0.92, "free_start": 0.36, "max_alpha": 1.00},
	{"label": "Medium / Balanced", "pin_end": 0.10, "mid_t": 0.46, "mid_alpha": 0.34, "free_start": 0.80, "max_alpha": 0.54},
	{"label": "Stiff / Heavy", "pin_end": 0.10, "mid_t": 0.55, "mid_alpha": 0.14, "free_start": 0.92, "max_alpha": 0.32},
]

const STRAP_WIDTH := 3
const STRAP_HALF_WIDTH := 0.025
const STRAP_DUMMY_CM := 6.0
const STRAP_LIMIT_ANGLE := 135.0
const LOWER_BODY_BONES := ["pelvis", "thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r"]

var manifest := {}
var character_id := "sparrow_rogue"
var character_label := "Sparrow (Rogue)"
var has_cloth_render := true
var motion := OdaMotion.new()
var bone_names := PackedStringArray()
var bone_parents := PackedInt32Array()
var bone_rest := PackedVector3Array()
var bone_index := {}

# Loaded LOD0 sections (metadata + packed arrays)
var sections: Array[Dictionary] = []
var cloak_section := {}

# Cloak / Cloth SimMesh
var sim_rest := PackedVector3Array()
var sim_indices := PackedInt32Array()
var sim_bones := PackedInt32Array()
var sim_weights := PackedFloat32Array()
var sim_alpha := PackedFloat32Array()
var sim_travel_cm := PackedFloat32Array()
var sim_default_alpha := PackedFloat32Array()
var sim_default_travel_cm := PackedFloat32Array()
var sim_depth_t := PackedFloat32Array()
var sim_raw_max_dist_cm := PackedFloat32Array()
var sim_settings := {}
var default_settings := {}
var simulation_method := SIM_PHASE_P_PROJECT
var sim_fixed_count := 0
var sim_moving_count := 0
var cloak_cloth := Cloth.new()

# Exact FMeshToMeshVertData mapping (render verts -> SimMesh)
var map_src_idx := PackedInt32Array()
var map_bary_dist := PackedFloat32Array()

# Y-fork cloak bones (11 virtual bones) & split-aware skinning
var cloak_bone_defs: Array[Dictionary] = []
var cloak_bone_skin_bones := PackedInt32Array()
var cloak_bone_skin_weights := PackedFloat32Array()
var cloak_bone_anim_pos := PackedVector3Array()
var cloak_bone_anim_rot: Array[Quaternion] = []
var _cloak_bone_anim_skin: Array[Transform3D] = []

# Colliders (tagged by anatomical group)
var sphere_defs: Array[Dictionary] = []
var connection_defs: Array = []
var standalone_ids: Array[int] = []
var collidable_groups := {
	"torso": true,
	"head": true,
	"upper_arm": true,
	"lower_arm": true,
	"upper_leg": true,
	"lower_leg": true,
	"floor": true,
}
const FLOOR_SPHERE_RADIUS := 40.0
var collider_radius_scale := 1.0
var ground_plane_y := 0.0

# Secondary strap chains (front skirt straps / ponytail)
var strap_chains: Array[Dictionary] = []
var _feather_mount := {}

# Per-frame simulation state
var stage_xf := Transform3D.IDENTITY
var stage_yaw := 0.0
var stage_jump_y := 0.0
var world_rot: Array[Quaternion] = []
var world_pos := PackedVector3Array()
var skin_xforms: Array[Transform3D] = []
var sim_targets := PackedVector3Array()
var sim_points := PackedVector3Array()
var cloak_targets := PackedVector3Array()
var cloak_points := PackedVector3Array()
var cloak_normals := PackedVector3Array()
var cloak_target_normals := PackedVector3Array()
var active_shapes: Array = []
var active_shape_groups := PackedStringArray()
var peak_offset_m := 0.0
var sim_peak_offset_m := 0.0
var bone_peak_offset_m := 0.0
var bone_vs_surface_rms_m := 0.0
var bone_vs_surface_max_m := 0.0

# Per-stage CPU timings (ms)
var sim_solve_ms := 0.0
var surface_map_ms := 0.0
var bone_map_ms := 0.0
var straps_ms := 0.0
var solve_ms := 0.0
var max_strap_angle_deg := 0.0
var last_error := ""

var _oda_bone_idx := {}
var _loaded := false

static func _vec2_array(raw: PackedByteArray, offset: int, byte_len: int) -> PackedVector2Array:
	var floats := raw.slice(offset, offset + byte_len).to_float32_array()
	var out := PackedVector2Array()
	@warning_ignore("integer_division")
	var count := floats.size() / 2
	out.resize(count)
	for i in count:
		var k := i * 2
		out[i] = Vector2(floats[k], floats[k + 1])
	return out

static func _vec3_array(raw: PackedByteArray, offset: int, byte_len: int) -> PackedVector3Array:
	var floats := raw.slice(offset, offset + byte_len).to_float32_array()
	var out := PackedVector3Array()
	@warning_ignore("integer_division")
	var count := floats.size() / 3
	out.resize(count)
	for i in count:
		var k := i * 3
		out[i] = Vector3(floats[k], floats[k + 1], floats[k + 2])
	return out

static func _i32_array(raw: PackedByteArray, offset: int, byte_len: int) -> PackedInt32Array:
	return raw.slice(offset, offset + byte_len).to_int32_array()

static func _f32_array(raw: PackedByteArray, offset: int, byte_len: int) -> PackedFloat32Array:
	return raw.slice(offset, offset + byte_len).to_float32_array()

static func compute_normals(points: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var normals := PackedVector3Array()
	normals.resize(points.size())
	for k in range(0, indices.size(), 3):
		var a := indices[k]
		var b := indices[k + 1]
		var c := indices[k + 2]
		var n := (points[b] - points[a]).cross(points[c] - points[a])
		normals[a] += n
		normals[b] += n
		normals[c] += n
	for i in normals.size():
		var len_sq := normals[i].length_squared()
		normals[i] = normals[i] / sqrt(len_sq) if len_sq > 1e-12 else Vector3.UP
	return normals

static func _tri_basis(a: Vector3, b: Vector3, c: Vector3) -> Basis:
	var x := b - a
	var x_sq := x.length_squared()
	if x_sq < 1e-10:
		return Basis.IDENTITY
	x /= sqrt(x_sq)
	var z := x.cross(c - a)
	var z_sq := z.length_squared()
	if z_sq < 1e-10:
		return Basis.IDENTITY
	z /= sqrt(z_sq)
	var y := z.cross(x)
	return Basis(x, y, z)

static func _classify_bone_group_fallback(bone_name: String) -> String:
	var n := bone_name.to_lower()
	if n == "root":
		return "floor"
	if "upperarm" in n or "clavicle" in n:
		return "upper_arm"
	if "lowerarm" in n or "hand" in n:
		return "lower_arm"
	if "thigh" in n:
		return "upper_leg"
	if "calf" in n or "foot" in n:
		return "lower_leg"
	if "head" in n or "neck" in n:
		return "head"
	return "torso"

func is_loaded() -> bool:
	return _loaded

func _load_motion(path: String, _character: String) -> OdaMotion:
	var source := OdaMotion.new()
	if not source.read_file(path):
		last_error = "Cannot load ODA motion JSON: " + path
		return null
	return source

func load_character(json_path: String, motion_path: String) -> bool:
	_loaded = false
	last_error = ""
	_feather_mount.clear()
	if not FileAccess.file_exists(json_path):
		last_error = "Missing manifest: " + json_path
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(json_path))
	if not parsed is Dictionary or parsed.get("version") != 1:
		last_error = "Invalid manifest JSON: " + json_path
		return false
	var bin_path := json_path.get_base_dir().path_join(str(parsed.get("binFile", "sparrow_rogue.bin")))
	if not FileAccess.file_exists(bin_path):
		last_error = "Missing binary blob: " + bin_path
		return false
	var raw := FileAccess.get_file_as_bytes(bin_path)
	if raw.is_empty():
		last_error = "Empty binary blob: " + bin_path
		return false
	var next_motion := _load_motion(motion_path, str(parsed.get("id", "sparrow_rogue")))
	if next_motion == null:
		return false

	manifest = parsed
	character_id = str(manifest.get("id", "sparrow_rogue"))
	character_label = str(manifest.get("label", manifest.get("name", "Sparrow (Rogue)")))
	has_cloth_render = bool(manifest.get("hasClothRender", true))
	motion = next_motion
	_oda_bone_idx.clear()
	for i in motion.order.size():
		_oda_bone_idx[motion.order[i]] = i

	bone_names.clear()
	bone_parents.clear()
	bone_rest.clear()
	bone_index.clear()
	var bones_raw: Array = manifest.bones
	for i in bones_raw.size():
		var b: Dictionary = bones_raw[i]
		var rpos: Array = b.rest
		bone_names.append(str(b.name))
		bone_parents.append(int(b.parent))
		bone_rest.append(Vector3(float(rpos[0]), float(rpos[1]), float(rpos[2])))
		bone_index[str(b.name)] = i

	sections.clear()
	cloak_section = {}
	for s_var in manifest.sections:
		var s: Dictionary = s_var
		var bufs: Dictionary = s.buffers
		var v_pair: Array = bufs.vertices
		var n_pair: Array = bufs.normals
		var b_pair: Array = bufs.bones
		var w_pair: Array = bufs.weights
		var i_pair: Array = bufs.indices
		var entry := {
			"index": int(s.index),
			"name": str(s.name),
			"vertexCount": int(s.vertexCount),
			"indexCount": int(s.indexCount),
			"isCloak": bool(s.isCloak),
			"visibleByDefault": bool(s.visibleByDefault),
			"vertices": _vec3_array(raw, int(v_pair[0]), int(v_pair[1])),
			"normals": _vec3_array(raw, int(n_pair[0]), int(n_pair[1])),
			"uvs": _vec2_array(raw, int(bufs.uvs[0]), int(bufs.uvs[1])) if bufs.has("uvs") else PackedVector2Array(),
			"tangents": _f32_array(raw, int(bufs.tangents[0]), int(bufs.tangents[1])) if bufs.has("tangents") else PackedFloat32Array(),
			"bones": _i32_array(raw, int(b_pair[0]), int(b_pair[1])),
			"weights": _f32_array(raw, int(w_pair[0]), int(w_pair[1])),
			"indices": _i32_array(raw, int(i_pair[0]), int(i_pair[1])),
		}
		sections.append(entry)
		if entry.isCloak:
			cloak_section = entry

	_init_sparrow_feather_mount()

	var sm: Dictionary = manifest.simMesh
	var sm_bufs: Dictionary = sm.buffers
	sim_rest = _vec3_array(raw, int(sm_bufs.vertices[0]), int(sm_bufs.vertices[1]))
	sim_indices = _i32_array(raw, int(sm_bufs.indices[0]), int(sm_bufs.indices[1]))
	sim_bones = _i32_array(raw, int(sm_bufs.bones[0]), int(sm_bufs.bones[1]))
	sim_weights = _f32_array(raw, int(sm_bufs.weights[0]), int(sm_bufs.weights[1]))
	sim_alpha = _f32_array(raw, int(sm_bufs.alpha[0]), int(sm_bufs.alpha[1]))
	sim_travel_cm = _f32_array(raw, int(sm_bufs.travelCm[0]), int(sm_bufs.travelCm[1]))
	sim_default_alpha = sim_alpha.duplicate()
	sim_default_travel_cm = sim_travel_cm.duplicate()
	if sm_bufs.has("depthT"):
		sim_depth_t = _f32_array(raw, int(sm_bufs.depthT[0]), int(sm_bufs.depthT[1]))
	else:
		sim_depth_t.resize(sim_rest.size())
		sim_depth_t.fill(1.0)
	if sm_bufs.has("rawMaxDistCm"):
		sim_raw_max_dist_cm = _f32_array(raw, int(sm_bufs.rawMaxDistCm[0]), int(sm_bufs.rawMaxDistCm[1]))
	else:
		sim_raw_max_dist_cm = sim_travel_cm.duplicate()

	if cloak_section.is_empty():
		# Procedural SimMesh character (e.g. Sparrow Default skirt grid)
		has_cloth_render = false
		var proc_uvs := PackedVector2Array()
		proc_uvs.resize(sim_rest.size())
		for vi in sim_rest.size():
			proc_uvs[vi] = Vector2(clampf(sim_rest[vi].x + 0.5, 0.0, 1.0), clampf(1.0 - sim_depth_t[vi], 0.0, 1.0))
		cloak_section = {
			"index": -1,
			"name": "PROCEDURAL_SKIRT",
			"vertexCount": sim_rest.size(),
			"indexCount": sim_indices.size(),
			"isCloak": true,
			"visibleByDefault": true,
			"vertices": sim_rest.duplicate(),
			"normals": compute_normals(sim_rest, sim_indices),
			"uvs": proc_uvs,
			"tangents": PackedFloat32Array(),
			"bones": sim_bones.duplicate(),
			"weights": sim_weights.duplicate(),
			"indices": sim_indices.duplicate(),
		}

	var cm: Dictionary = manifest.cloakMapping
	var cm_bufs: Dictionary = cm.buffers
	map_src_idx = _i32_array(raw, int(cm_bufs.srcIdx[0]), int(cm_bufs.srcIdx[1]))
	map_bary_dist = _f32_array(raw, int(cm_bufs.baryDist[0]), int(cm_bufs.baryDist[1]))

	_sanitize_cloak_mapping()

	cloak_bone_defs.clear()
	if manifest.has("cloakBones"):
		for cb_var in manifest.cloakBones:
			var cb: Dictionary = cb_var
			var tri: Array = cb.simTri
			var bry: Array = cb.simBary
			var rp: Array = cb.rest
			cloak_bone_defs.append({
				"boneIndex": int(cb.boneIndex),
				"name": str(cb.name),
				"parent": int(cb.parent),
				"branch": str(cb.branch),
				"isRoot": bool(cb.isRoot),
				"rest": Vector3(float(rp[0]), float(rp[1]), float(rp[2])),
				"simTri": PackedInt32Array([int(tri[0]), int(tri[1]), int(tri[2])]),
				"simBary": Vector3(float(bry[0]), float(bry[1]), float(bry[2])),
				"alpha": float(cb.alpha),
			})
	if manifest.has("cloakBoneSkin"):
		var cbs_bufs: Dictionary = manifest.cloakBoneSkin.buffers
		cloak_bone_skin_bones = _i32_array(raw, int(cbs_bufs.bones[0]), int(cbs_bufs.bones[1]))
		cloak_bone_skin_weights = _f32_array(raw, int(cbs_bufs.weights[0]), int(cbs_bufs.weights[1]))
	else:
		cloak_bone_skin_bones = cloak_section.bones.duplicate()
		cloak_bone_skin_weights = cloak_section.weights.duplicate()

	default_settings = sm.settings.duplicate(true)
	# Old manifests can still name the retired comparison solver.
	if not _native_method(int(default_settings.get("simulationMethod", SIM_PHASE_P_PROJECT))):
		default_settings.simulationMethod = SIM_PHASE_P_PROJECT
	sim_settings = default_settings.duplicate(true)
	simulation_method = int(sim_settings.get("simulationMethod", SIM_PHASE_P_PROJECT))
	for grp in COLLIDABLE_GROUP_ORDER:
		collidable_groups[grp] = true
	collider_radius_scale = 1.0

	if not reconfigure_cloak_alpha():
		last_error = "EzClothSolver failed to configure SimMesh (native build missing?)"
		return false

	sphere_defs.clear()
	for sp_var in manifest.colliders.spheres:
		var sp: Dictionary = sp_var
		var c: Array = sp.center
		var bn := str(sp.boneName)
		sphere_defs.append({
			"bone": int(sp.bone),
			"boneName": bn,
			"group": str(sp.get("group", _classify_bone_group_fallback(bn))),
			"center": Vector3(float(c[0]), float(c[1]), float(c[2])),
			"radius": float(sp.radius),
		})
	connection_defs = manifest.colliders.connections.duplicate(true)
	standalone_ids.clear()
	for sid in manifest.colliders.standaloneSpheres:
		standalone_ids.append(int(sid))

	_sanitize_and_refit_paragon_colliders()

	if not _configure_straps():
		last_error = "Failed to configure secondary strap EzCloth ribbons"
		return false

	var bcount := bone_names.size()
	world_rot.resize(bcount)
	world_pos.resize(bcount)
	skin_xforms.resize(bcount)
	cloak_bone_anim_pos.resize(cloak_bone_defs.size())
	cloak_bone_anim_rot.resize(cloak_bone_defs.size())
	_cloak_bone_anim_skin.resize(cloak_bone_defs.size())
	sim_targets = sim_rest.duplicate()
	sim_points = sim_rest.duplicate()
	cloak_targets = cloak_section.vertices.duplicate()
	cloak_points = cloak_section.vertices.duplicate()
	cloak_normals = cloak_section.normals.duplicate()
	cloak_target_normals = cloak_section.normals.duplicate()
	_loaded = true
	return true

func _update_alpha_counts() -> void:
	var fixed := 0
	for i in sim_alpha.size():
		if sim_alpha[i] <= FIXED_ALPHA_THRESHOLD or sim_travel_cm[i] <= 0.0:
			fixed += 1
	sim_fixed_count = fixed
	sim_moving_count = sim_alpha.size() - fixed

func reconfigure_cloak_alpha() -> bool:
	var cfg := sim_settings.duplicate(true)
	cfg.travelCm = sim_travel_cm
	cfg.simulationMethod = clampi(simulation_method, 0, 2)
	var next_cloth := Cloth.new()
	if not next_cloth.configure(sim_rest, sim_indices, sim_alpha, cfg):
		return false
	cloak_cloth = next_cloth
	_update_alpha_counts()
	return true

static func _native_method(method: int) -> bool:
	return method >= SIM_PHASE_P_PROJECT and method <= SIM_XPBD_SOFT

func apply_live_settings(patch: Dictionary, reconfigure_needed := false) -> bool:
	if patch.has("simulationMethod") and not _native_method(int(patch.simulationMethod)):
		last_error = "Expected an EzCloth simulation method"
		return false
	for k in patch.keys():
		if k == "gravity" and patch[k] is Dictionary:
			sim_settings["gravity"] = patch[k].duplicate(true)
		else:
			sim_settings[k] = patch[k]
	if patch.has("simulationMethod"):
		simulation_method = int(patch["simulationMethod"])
	var cfg := sim_settings.duplicate(true)
	cfg.simulationMethod = clampi(simulation_method, 0, 2)
	if reconfigure_needed:
		return reconfigure_cloak_alpha()
	if cloak_cloth.update_settings(cfg):
		return true
	return reconfigure_cloak_alpha()

func set_simulation_method(method: int) -> bool:
	return apply_live_settings({"simulationMethod": method}, false)

func reset_physics_defaults() -> bool:
	sim_settings = default_settings.duplicate(true)
	simulation_method = int(sim_settings.get("simulationMethod", SIM_PHASE_P_PROJECT))
	for grp in COLLIDABLE_GROUP_ORDER:
		collidable_groups[grp] = true
	collider_radius_scale = 1.0
	return reset_alpha_default()

func reset_alpha_default() -> bool:
	sim_alpha = sim_default_alpha.duplicate()
	sim_travel_cm = sim_default_travel_cm.duplicate()
	return reconfigure_cloak_alpha()

func apply_alpha_gradient(pin_end_t: float, mid_t: float, mid_alpha: float, free_start_t: float, max_alpha: float) -> bool:
	var p0 := clampf(pin_end_t, 0.0, 0.85)
	var p1 := clampf(maxf(mid_t, p0 + 0.02), 0.02, 0.96)
	var p2 := clampf(maxf(free_start_t, p1 + 0.02), 0.04, 1.0)
	var ma := clampf(mid_alpha, 0.0, 1.0)
	var mx := clampf(max_alpha, 0.0, 1.0)
	for i in sim_alpha.size():
		var raw_d := sim_raw_max_dist_cm[i]
		if raw_d <= 0.0 or sim_depth_t[i] <= p0:
			sim_alpha[i] = 0.0
			sim_travel_cm[i] = 0.0
			continue
		var t := sim_depth_t[i]
		var a := mx
		if t < p1:
			a = lerpf(0.0, ma, (t - p0) / maxf(1e-5, p1 - p0))
		elif t < p2:
			a = lerpf(ma, mx, (t - p1) / maxf(1e-5, p2 - p1))
		a = clampf(a, 0.0, 1.0)
		if a <= FIXED_ALPHA_THRESHOLD:
			sim_alpha[i] = 0.0
			sim_travel_cm[i] = 0.0
		else:
			sim_alpha[i] = a
			sim_travel_cm[i] = minf(maxf(raw_d, 25.0), 85.0) * (0.15 + 0.85 * a)
	return reconfigure_cloak_alpha()

func apply_alpha_preset(index: int) -> bool:
	if index < 0 or index >= ALPHA_PRESETS.size():
		return false
	var pr: Dictionary = ALPHA_PRESETS[index]
	return apply_alpha_gradient(pr.pin_end, pr.mid_t, pr.mid_alpha, pr.free_start, pr.max_alpha)

func paint_alpha_at_world(hit_pos: Vector3, radius_m: float, target_alpha: float, strength := 0.65, reconfigure_now := true) -> int:
	if radius_m <= 1e-4 or sim_points.size() != sim_alpha.size():
		return 0
	var r_sq := radius_m * radius_m
	var s := clampf(strength, 0.05, 1.0)
	var dst := clampf(target_alpha, 0.0, 1.0)
	var affected := 0
	for i in sim_points.size():
		var raw_d := sim_raw_max_dist_cm[i]
		if raw_d <= 0.0:
			continue
		var d_sq := sim_points[i].distance_squared_to(hit_pos)
		if d_sq >= r_sq:
			continue
		var d := sqrt(d_sq)
		var w := 0.5 * (1.0 + cos(PI * d / radius_m)) * s
		var a := clampf(lerpf(sim_alpha[i], dst, w), 0.0, 1.0)
		if a <= FIXED_ALPHA_THRESHOLD:
			sim_alpha[i] = 0.0
			sim_travel_cm[i] = 0.0
		else:
			sim_alpha[i] = a
			sim_travel_cm[i] = minf(maxf(raw_d, 25.0), 85.0) * (0.15 + 0.85 * a)
		affected += 1
	if affected > 0 and reconfigure_now:
		reconfigure_cloak_alpha()
	return affected

func raycast_simmesh(ray_origin: Vector3, ray_dir: Vector3, offset := Vector3.ZERO) -> Dictionary:
	var dir := ray_dir.normalized()
	var best_t := INF
	var best_pos := Vector3.ZERO
	var best_nrm := Vector3.UP
	for k in range(0, sim_indices.size(), 3):
		var a := sim_points[sim_indices[k]] + offset
		var b := sim_points[sim_indices[k + 1]] + offset
		var c := sim_points[sim_indices[k + 2]] + offset
		var e1 := b - a
		var e2 := c - a
		var h := dir.cross(e2)
		var det := e1.dot(h)
		if absf(det) < 1e-7:
			continue
		var inv_det := 1.0 / det
		var s := ray_origin - a
		var u := inv_det * s.dot(h)
		if u < 0.0 or u > 1.0:
			continue
		var q := s.cross(e1)
		var v := inv_det * dir.dot(q)
		if v < 0.0 or u + v > 1.0:
			continue
		var t := inv_det * e2.dot(q)
		if t > 0.001 and t < best_t:
			best_t = t
			best_pos = ray_origin + dir * t
			var n := e1.cross(e2).normalized()
			if n.dot(dir) > 0.0:
				n = -n
			best_nrm = n
	if best_t < INF:
		return {"hit": true, "pos": best_pos, "normal": best_nrm, "dist": best_t}
	return {"hit": false}

func export_settings_dict(extra_ui := {}) -> Dictionary:
	var saved_sim := sim_settings.duplicate(true)
	saved_sim.erase("travelCm")
	var alpha_arr: Array = []
	alpha_arr.resize(sim_alpha.size())
	var travel_arr: Array = []
	travel_arr.resize(sim_travel_cm.size())
	for i in sim_alpha.size():
		alpha_arr[i] = snappedf(sim_alpha[i], 0.0001)
		travel_arr[i] = snappedf(sim_travel_cm[i], 0.01)
	return {
		"version": 1,
		"characterId": character_id,
		"simulationMethod": simulation_method,
		"simSettings": saved_sim,
		"collidableGroups": collidable_groups.duplicate(true),
		"colliderRadiusScale": collider_radius_scale,
		"simAlpha": alpha_arr,
		"simTravelCm": travel_arr,
		"ui": extra_ui.duplicate(true),
	}

func import_settings_dict(data: Dictionary, reset_sim := false) -> bool:
	if not data.has("simSettings") or not data.simSettings is Dictionary:
		last_error = "Invalid settings dictionary (missing simSettings)"
		return false
	var next_sim: Dictionary = default_settings.duplicate(true)
	for k in data.simSettings.keys():
		if k == "gravity" and data.simSettings[k] is Dictionary:
			next_sim["gravity"] = data.simSettings[k].duplicate(true)
		else:
			next_sim[k] = data.simSettings[k]
	var method := int(data.get("simulationMethod", next_sim.get("simulationMethod", 0)))
	if not _native_method(method) or not _native_method(int(next_sim.get("simulationMethod", 0))):
		last_error = "Preset requires an unsupported simulation method"
		return false
	sim_settings = next_sim
	simulation_method = method
	sim_settings["simulationMethod"] = simulation_method

	if data.has("collidableGroups") and data.collidableGroups is Dictionary:
		for grp in COLLIDABLE_GROUP_ORDER:
			if data.collidableGroups.has(grp):
				collidable_groups[grp] = bool(data.collidableGroups[grp])
	if data.has("colliderRadiusScale"):
		collider_radius_scale = clampf(float(data.colliderRadiusScale), 0.5, 2.0)

	var alpha_changed := false
	if data.has("simAlpha") and data.simAlpha is Array and data.simAlpha.size() == sim_alpha.size():
		for i in sim_alpha.size():
			var a := clampf(float(data.simAlpha[i]), 0.0, 1.0)
			if absf(sim_alpha[i] - a) > 1e-5:
				alpha_changed = true
			sim_alpha[i] = a
	if data.has("simTravelCm") and data.simTravelCm is Array and data.simTravelCm.size() == sim_travel_cm.size():
		for i in sim_travel_cm.size():
			sim_travel_cm[i] = clampf(float(data.simTravelCm[i]), 0.0, 500.0)

	if alpha_changed or reset_sim:
		return reconfigure_cloak_alpha()
	return apply_live_settings({}, false)

func save_settings_file(path: String, extra_ui := {}) -> bool:
	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	var dir_path := abs_path.get_base_dir()
	if not dir_path.is_empty():
		DirAccess.make_dir_recursive_absolute(dir_path)
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		last_error = "Cannot write settings file: " + abs_path
		return false
	f.store_string(JSON.stringify(export_settings_dict(extra_ui), "  "))
	f.close()
	return true

func load_settings_file(path: String) -> Dictionary:
	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	if not FileAccess.file_exists(abs_path):
		return {"ok": false, "data": {}, "error": "Missing settings file: " + abs_path}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(abs_path))
	if not parsed is Dictionary or parsed.get("version") != 1:
		return {"ok": false, "data": {}, "error": "Invalid settings JSON format"}
	if not import_settings_dict(parsed, false):
		return {"ok": false, "data": {}, "error": last_error}
	return {"ok": true, "data": parsed, "error": ""}

func _sanitize_cloak_mapping() -> void:
	if sim_rest.is_empty() or map_src_idx.is_empty() or map_bary_dist.is_empty():
		return
	var verts: PackedVector3Array = cloak_section.vertices
	@warning_ignore("integer_division")
	var cnt := mini(verts.size(), map_src_idx.size() / 3)
	for k in cnt:
		var s := k * 3
		var b := k * 4
		var b0 := map_bary_dist[b]
		var b1 := map_bary_dist[b + 1]
		var b2 := map_bary_dist[b + 2]
		if minf(b0, minf(b1, b2)) >= 0.0:
			continue
		b0 = maxf(b0, 0.0)
		b1 = maxf(b1, 0.0)
		b2 = maxf(b2, 0.0)
		var bsum := b0 + b1 + b2
		if bsum > 1e-6:
			b0 /= bsum; b1 /= bsum; b2 /= bsum
		else:
			b0 = 1.0 / 3.0; b1 = 1.0 / 3.0; b2 = 1.0 / 3.0
		var p0 := sim_rest[map_src_idx[s]]
		var p1 := sim_rest[map_src_idx[s + 1]]
		var p2 := sim_rest[map_src_idx[s + 2]]
		var proj := p0 * b0 + p1 * b1 + p2 * b2
		var fn := (p1 - p0).cross(p2 - p0)
		var l2 := fn.length_squared()
		fn = (fn / sqrt(l2)) if l2 > 1e-12 else Vector3.UP
		map_bary_dist[b] = b0
		map_bary_dist[b + 1] = b1
		map_bary_dist[b + 2] = b2
		map_bary_dist[b + 3] = (verts[k] - proj).dot(fn)

func _init_sparrow_feather_mount() -> void:
	_feather_mount.clear()
	var feather_sec := {}
	var hair_sec := {}
	for s in sections:
		var sname := str(s.name)
		if sname == "M08_Feather":
			feather_sec = s
		elif sname == "M06_Hairsheets" or (hair_sec.is_empty() and sname == "M09_Hairsheets"):
			hair_sec = s
	if feather_sec.is_empty() or hair_sec.is_empty():
		return
	var f_bi := int(bone_index.get("feathers", -1))
	var p1_bi := int(bone_index.get("ponytail_01", -1))
	var p2_bi := int(bone_index.get("ponytail_02", -1))
	var hd_bi := int(bone_index.get("head", -1))
	if f_bi < 0 or p1_bi < 0 or p2_bi < 0 or hd_bi < 0:
		return

	# Keep M08_Feather 100% bound to the dedicated feathers bone (prevents LBS shrinkage).
	var f_verts: PackedVector3Array = feather_sec.vertices
	var f_count := f_verts.size()
	var f_bones: PackedInt32Array = feather_sec.bones
	var f_weights: PackedFloat32Array = feather_sec.weights
	if f_count == 0 or f_bones.size() < f_count * 4 or f_weights.size() < f_count * 4:
		return
	for fv in f_count:
		var fb := fv * 4
		f_bones[fb] = f_bi
		f_bones[fb + 1] = 0
		f_bones[fb + 2] = 0
		f_bones[fb + 3] = 0
		f_weights[fb] = 1.0
		f_weights[fb + 1] = 0.0
		f_weights[fb + 2] = 0.0
		f_weights[fb + 3] = 0.0
	feather_sec.bones = f_bones
	feather_sec.weights = f_weights

	var pony_set := {}
	for bn in ["ponytail_01", "ponytail_02", "ponytail_03", "ponytail_04"]:
		var bi := int(bone_index.get(bn, -1))
		if bi >= 0:
			pony_set[bi] = true
	var h_verts: PackedVector3Array = hair_sec.vertices
	var h_bones: PackedInt32Array = hair_sec.bones
	var h_weights: PackedFloat32Array = hair_sec.weights
	var hair_candidates := PackedInt32Array()
	for hv in h_verts.size():
		var hb := hv * 4
		for k in 4:
			if h_weights[hb + k] > 0.0 and pony_set.has(h_bones[hb + k]):
				hair_candidates.append(hv)
				break
	if hair_candidates.is_empty():
		return

	var pairs: Array = []
	for fv in f_count:
		var fp := f_verts[fv]
		var best_d2 := INF
		var best_hv := -1
		for hv in hair_candidates:
			var d2 := fp.distance_squared_to(h_verts[hv])
			if d2 < best_d2:
				best_d2 = d2
				best_hv = hv
		if best_hv >= 0:
			pairs.append([best_d2, best_hv])
	if pairs.is_empty():
		return
	pairs.sort_custom(func(p0: Array, p1: Array) -> bool: return float(p0[0]) < float(p1[0]))
	var sample_n := mini(12, pairs.size())
	var anchor_sum := Vector3.ZERO
	var sum1 := 0.0
	var sum2 := 0.0
	var sumh := 0.0
	for si in sample_n:
		var hv: int = pairs[si][1]
		anchor_sum += h_verts[hv]
		var hb := hv * 4
		for k in 4:
			var bi := h_bones[hb + k]
			var w := h_weights[hb + k]
			if w <= 0.0:
				continue
			if bi == p1_bi:
				sum1 += w
			elif bi == p2_bi:
				sum2 += w
			elif bi == hd_bi:
				sumh += w
	var w_tot := sum1 + sum2 + sumh
	if w_tot <= 1e-6:
		return
	_feather_mount = {
		"bi": f_bi,
		"p1": p1_bi,
		"p2": p2_bi,
		"hd": hd_bi,
		"anchor": anchor_sum / float(sample_n),
		"w1": sum1 / w_tot,
		"w2": sum2 / w_tot,
		"wh": sumh / w_tot,
	}

func _sync_sparrow_feather_bone() -> void:
	if _feather_mount.is_empty():
		return
	var f_bi: int = _feather_mount.bi
	var p1: int = _feather_mount.p1
	var p2: int = _feather_mount.p2
	var hd: int = _feather_mount.hd
	var anchor_rest: Vector3 = _feather_mount.anchor
	var w1: float = _feather_mount.w1
	var w2: float = _feather_mount.w2
	var wh: float = _feather_mount.wh
	var anchor_now := (skin_xforms[p1] * anchor_rest) * w1 \
		+ (skin_xforms[p2] * anchor_rest) * w2 \
		+ (skin_xforms[hd] * anchor_rest) * wh
	var q1 := world_rot[p1].normalized()
	var q2 := world_rot[p2].normalized()
	var qh := world_rot[hd].normalized()
	var q_p12 := q1.slerp(q2, w2 / maxf(1e-5, w1 + w2)).normalized()
	var q_now := q_p12.slerp(qh, wh).normalized()
	var basis := Basis(q_now)
	world_rot[f_bi] = q_now
	world_pos[f_bi] = anchor_now + basis * (bone_rest[f_bi] - anchor_rest)
	skin_xforms[f_bi] = Transform3D(basis, anchor_now - basis * anchor_rest)

func _sanitize_and_refit_paragon_colliders() -> void:
	# Replace corrupt/oversized/duplicate UE4 collision spheres with tight
	# anatomical ClothSim-Modeling colliders derived from actual bone rest poses.
	var s := 1.15 if character_id == "gideon_default" else 1.0
	var is_sparrow := character_id == "sparrow_default" or character_id == "sparrow_rogue"
	var defs: Array[Dictionary] = []
	var conns: Array = []
	var standalones: Array[int] = []
	var add_sph := func(bname: String, grp: String, offset: Vector3, rad: float) -> int:
		var bi := int(bone_index.get(bname, -1))
		if bi < 0:
			return -1
		var idx := defs.size()
		defs.append({
			"bone": bi,
			"boneName": bname,
			"group": grp,
			"center": bone_rest[bi] + offset,
			"radius": rad * s,
		})
		return idx

	# 1. Ground plane proxy on root.
	var root_i: int = add_sph.call("root", "floor", Vector3.ZERO, FLOOR_SPHERE_RADIUS / s)
	if root_i >= 0:
		standalones.append(root_i)

	# 2. Head (snug occiput-fitted sphere) + Neck tapered capsule.
	var head_i: int = add_sph.call("head", "head", Vector3(0.0, 0.055 * s, 0.010 * s if is_sparrow else 0.0), 0.072 if is_sparrow else 0.076)
	var neck_b := "neck_01" if bone_index.has("neck_01") else ("neck_02" if bone_index.has("neck_02") else "")
	var neck_i: int = add_sph.call(neck_b, "head", Vector3(0.0, 0.0, 0.004 * s) if is_sparrow else Vector3.ZERO, 0.044 if is_sparrow else 0.052) if neck_b != "" else -1
	var head_base_i: int = add_sph.call("head", "head", Vector3(0.0, 0.010 * s, (-0.002 if is_sparrow else -0.008) * s), 0.042 if is_sparrow else 0.048)
	if head_i >= 0:
		standalones.append(head_i)
	if neck_i >= 0 and head_base_i >= 0:
		conns.append([neck_i, head_base_i])

	# 3. Torso spine chain (tight, no duplicate spheres, no 17.9cm pelvis bubble).
	var pel_i: int = add_sph.call("pelvis", "torso", Vector3(0.0, 0.0, -0.010 * s), 0.118)
	var sp1_i: int = add_sph.call("spine_01", "torso", Vector3(0.0, 0.0, -0.008 * s), 0.106)
	var sp2_i: int = add_sph.call("spine_02", "torso", Vector3(0.0, 0.0, -0.006 * s), 0.114 if is_sparrow else 0.116)
	var sp3_i: int = add_sph.call("spine_03", "torso", Vector3(0.0, 0.0, -0.010 * s), 0.112 if is_sparrow else 0.120)
	if pel_i >= 0 and sp1_i >= 0: conns.append([pel_i, sp1_i])
	if sp1_i >= 0 and sp2_i >= 0: conns.append([sp1_i, sp2_i])
	if sp2_i >= 0 and sp3_i >= 0: conns.append([sp2_i, sp3_i])

	if is_sparrow:
		# Pectoral chest spheres + collarbone/trapezius capsules so ponytail glides smoothly over shoulder/chest.
		var ch_l: int = add_sph.call("spine_03", "torso", Vector3(0.068 * s, 0.056 * s, 0.036 * s), 0.060)
		var ch_r: int = add_sph.call("spine_03", "torso", Vector3(-0.068 * s, 0.056 * s, 0.036 * s), 0.060)
		if ch_l >= 0: standalones.append(ch_l)
		if ch_r >= 0: standalones.append(ch_r)
		if neck_b != "":
			var col_start: int = add_sph.call(neck_b, "torso", Vector3(0.0, 0.0, 0.004 * s), 0.040)
			var sh_l: int = add_sph.call("upperarm_l", "torso", Vector3(-0.025 * s, -0.024 * s, 0.014 * s), 0.048)
			var sh_r: int = add_sph.call("upperarm_r", "torso", Vector3(0.025 * s, -0.024 * s, 0.014 * s), 0.048)
			if col_start >= 0 and sh_l >= 0: conns.append([col_start, sh_l])
			if col_start >= 0 and sh_r >= 0: conns.append([col_start, sh_r])

	# 4. Upper & lower arm tapered capsules (NO clavicle/shoulder/hand spheres).
	for side in ["l", "r"]:
		var ua: int = add_sph.call("upperarm_" + side, "upper_arm", Vector3.ZERO, 0.046 if is_sparrow else 0.050)
		var la_u: int = add_sph.call("lowerarm_" + side, "upper_arm", Vector3.ZERO, 0.038 if is_sparrow else 0.040)
		var la_l: int = add_sph.call("lowerarm_" + side, "lower_arm", Vector3.ZERO, 0.038 if is_sparrow else 0.040)
		var hn: int = add_sph.call("hand_" + side, "lower_arm", Vector3.ZERO, 0.030)
		if ua >= 0 and la_u >= 0: conns.append([ua, la_u])
		if la_l >= 0 and hn >= 0: conns.append([la_l, hn])

	# 5. Leg tapered capsules covering glutes seamlessly (NO separate hip sphere, NO corrupt links).
	for side in ["l", "r"]:
		var th: int = add_sph.call("thigh_" + side, "upper_leg", Vector3(0.0, -0.008 * s, -0.025 * s), 0.096)
		var cf_u: int = add_sph.call("calf_" + side, "upper_leg", Vector3.ZERO, 0.056)
		var cf_l: int = add_sph.call("calf_" + side, "lower_leg", Vector3.ZERO, 0.056)
		var ft: int = add_sph.call("foot_" + side, "lower_leg", Vector3(0.0, 0.020 * s, -0.004 * s), 0.036)
		if th >= 0 and cf_u >= 0: conns.append([th, cf_u])
		if cf_l >= 0 and ft >= 0: conns.append([cf_l, ft])

	if not defs.is_empty():
		sphere_defs = defs
		connection_defs = conns
		standalone_ids = standalones

func _append_authored_chain(list: Array, existing_names: Dictionary, chain_name: String, bnames: Array) -> void:
	if existing_names.has(chain_name):
		return
	var ids: Array = []
	var pos: Array = []
	for bn in bnames:
		var bi := int(bone_index.get(bn, -1))
		if bi < 0:
			return
		ids.append(bi)
		var rp := bone_rest[bi]
		pos.append([rp.x, rp.y, rp.z])
	if ids.size() < 2:
		return
	var parent_bi := bone_parents[int(ids[0])]
	if parent_bi < 0:
		parent_bi = int(bone_index.get("pelvis", 0))
	list.append({
		"name": chain_name,
		"parentBone": parent_bi,
		"boneNames": bnames,
		"boneIndices": ids,
		"positions": pos,
	})
	existing_names[chain_name] = true

func _configure_straps() -> bool:
	strap_chains.clear()
	var chain_specs: Array = manifest.strapChains.duplicate(true)
	var existing := {}
	for c_var in chain_specs:
		existing[str(c_var.name)] = true
	if character_id == "sparrow_default":
		_append_authored_chain(chain_specs, existing, "skirt_front_cloth", ["skirt_front_cloth_01", "skirt_front_cloth_02"])
		_append_authored_chain(chain_specs, existing, "skirt_back_cloth", ["skirt_back_cloth_01", "skirt_back_cloth_02"])
		_append_authored_chain(chain_specs, existing, "skirt_cloth_l", ["skirt_cloth_l_01", "skirt_cloth_l_02"])
		_append_authored_chain(chain_specs, existing, "front_strap", ["front_strap_01", "front_strap_02"])
		_append_authored_chain(chain_specs, existing, "back_tail_cloth", ["back_tail_cloth_01", "back_tail_cloth_02"])
		_append_authored_chain(chain_specs, existing, "chest_cloth_l", ["chest_cloth_l_01", "chest_cloth_l_02"])
		_append_authored_chain(chain_specs, existing, "chest_cloth_r", ["chest_cloth_r_01", "chest_cloth_r_02"])
	elif character_id == "sparrow_rogue":
		_append_authored_chain(chain_specs, existing, "back_tail_cloth", ["back_tail_cloth_01", "back_tail_cloth_02"])
		_append_authored_chain(chain_specs, existing, "front_strap", ["front_strap_01", "front_strap_02"])
		_append_authored_chain(chain_specs, existing, "ponytail_hood", ["ponytail_hood_01", "ponytail_hood_02", "ponytail_hood_03", "ponytail_hood_04"])
	for c_var in chain_specs:
		var ch: Dictionary = c_var
		var ids := PackedInt32Array()
		for bi in ch.boneIndices:
			ids.append(int(bi))
		var centers := PackedVector3Array()
		for p in ch.positions:
			centers.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
		if centers.size() < 2:
			return false
		var tip: Vector3 = centers[-1] + centers[-2].direction_to(centers[-1]) * (STRAP_DUMMY_CM * 0.01)
		centers.append(tip)
		var axis := centers[0].direction_to(tip)
		if axis.is_zero_approx():
			return false
		var is_hair_strap := "ponytail" in str(ch.name)
		var half_w := 0.010 if is_hair_strap else STRAP_HALF_WIDTH
		var side := axis.cross(Vector3.BACK if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized() * half_w
		var rest := PackedVector3Array()
		var alpha := PackedFloat32Array()
		var travel := PackedFloat32Array()
		var dist_mask := PackedFloat32Array()
		var rows := centers.size()
		var root_rows := maxi(1, int(ceil(float(rows - 1) * 0.4)))
		for r in rows:
			rest.append_array([centers[r] - side, centers[r], centers[r] + side])
			var t := float(r) / float(rows - 1)
			var w := 0.0 if r == 0 else clampf(remap(t, 0.0, 0.5, 0.0, 1.0), 0.0, 1.0)
			alpha.append_array([w, w, w])
			var tr := 0.0 if r == 0 else (45.0 * t if is_hair_strap else 28.0 * t)
			travel.append_array([tr, tr, tr])
			# Long chains keep distance constraints active near fixed roots only.
			var dm := 1.0 if ((r <= 1) if is_hair_strap else (rows < 4 or r <= root_rows)) else 0.0
			dist_mask.append_array([dm, dm, dm])
		var strap_settings := {
			"gravity": {"x": 0.0, "y": 0.0, "z": -540.0 if is_hair_strap else -740.0},
			"standardStiffness": 0.90 if is_hair_strap else 0.88,
			"stretchStiffness": 0.82 if is_hair_strap else 0.72,
			"bendStiffness": 0.07 if is_hair_strap else 0.18,
			"enableStretch": true,
			"enableBend": true,
			"damping": 0.022 if is_hair_strap else 0.06,
			"stiffness": 0.010 if is_hair_strap else 0.015,
			"worldDampingLocation": 0.10 if is_hair_strap else 0.25,
			"worldDampingRotation": 0.12 if is_hair_strap else 0.25,
			"allowedStretch": 0.04 if is_hair_strap else 0.06,
			"particleRadius": 0.8 if is_hair_strap else 1.0,
			"particleFriction": 0.05 if is_hair_strap else 0.25,
			"fixedVertexAlpha": 10,
			"subSteps": 3,
			"targetFramerate": 60,
			"useFixedTimeStep": true,
			"railWidth": STRAP_WIDTH,
			"travelCm": travel,
			"distanceMask": dist_mask,
		}
		var cloth := Cloth.new()
		if not cloth.configure(rest, Cloth.grid_indices(STRAP_WIDTH, rows), alpha, strap_settings):
			return false
		strap_chains.append({
			"name": str(ch.name),
			"parentBone": int(ch.parentBone),
			"ids": ids,
			"centers": centers,
			"rest": rest,
			"alpha": alpha,
			"cloth": cloth,
		})
	return true

func _sample_oda_frame(clip_key: String, time: float) -> Dictionary:
	var clip: Dictionary = motion.clips[clip_key]
	var frames: Array = clip.frames
	var pos := fposmod(time, float(clip.duration)) / float(clip.duration) * frames.size()
	var lower := floori(pos) % frames.size()
	var a: Dictionary = frames[lower]
	var b: Dictionary = frames[(lower + 1) % frames.size()]
	var t := pos - floorf(pos)
	var lt_a: Array = a.lt
	var lt_b: Array = b.lt
	var lt := Vector3(lt_a[0], lt_a[1], lt_a[2]).lerp(Vector3(lt_b[0], lt_b[1], lt_b[2]), t)
	var rot := {}
	for i in motion.order.size():
		var qa: Array = a.q[i]
		var qb: Array = b.q[i]
		var q0 := Quaternion(qa[0], qa[1], qa[2], qa[3]).normalized()
		var q1 := Quaternion(qb[0], qb[1], qb[2], qb[3]).normalized()
		rot[motion.order[i]] = q0.slerp(q1, t)
	return {"lt": lt, "rot": rot}

func _resolve_retarget_rot(spec: Variant, oda_rot: Dictionary) -> Quaternion:
	if spec is String:
		return oda_rot.get(spec, Quaternion.IDENTITY)
	if spec is Array and spec.size() == 3:
		var q0: Quaternion = oda_rot.get(str(spec[0]), Quaternion.IDENTITY)
		var q1: Quaternion = oda_rot.get(str(spec[1]), Quaternion.IDENTITY)
		return q0.slerp(q1, float(spec[2]))
	return Quaternion.IDENTITY

func _build_skeleton_pose(clip_key: String, time: float) -> void:
	var sample := _sample_oda_frame(clip_key, time)
	var lt: Vector3 = sample.lt
	var oda_rot: Dictionary = sample.rot
	var retarget: Dictionary = manifest.odaRetarget
	var pelvis_idx: int = bone_index["pelvis"]

	for i in bone_names.size():
		var bn := bone_names[i]
		var par := bone_parents[i]
		if par == -1:
			world_rot[i] = Quaternion.IDENTITY
			world_pos[i] = Vector3.ZERO
		elif i == pelvis_idx:
			world_rot[i] = oda_rot["LowerTorso"]
			world_pos[i] = bone_rest[i] + lt * bone_rest[i].y
		else:
			world_rot[i] = _resolve_retarget_rot(retarget[bn], oda_rot) if retarget.has(bn) else world_rot[par]
			world_pos[i] = world_pos[par] + world_rot[par] * (bone_rest[i] - bone_rest[par])
		var basis := Basis(world_rot[i])
		skin_xforms[i] = Transform3D(basis, world_pos[i] - basis * bone_rest[i])

func _build_rest_pose() -> void:
	for i in bone_names.size():
		world_rot[i] = Quaternion.IDENTITY
		world_pos[i] = bone_rest[i]
		skin_xforms[i] = Transform3D.IDENTITY

func _scaled_radius(sp: Dictionary) -> float:
	var grp := str(sp.group)
	if grp == "floor":
		return float(sp.radius)
	return float(sp.radius) * collider_radius_scale

func _build_colliders() -> Array:
	var centers := PackedVector3Array()
	centers.resize(sphere_defs.size())
	for i in sphere_defs.size():
		var sp: Dictionary = sphere_defs[i]
		centers[i] = skin_xforms[sp.bone] * sp.center
	var shapes: Array = []
	active_shape_groups.clear()
	for pair in connection_defs:
		var a := int(pair[0])
		var b := int(pair[1])
		var ga := str(sphere_defs[a].group)
		var gb := str(sphere_defs[b].group)
		if not collidable_groups.get(ga, true) and not collidable_groups.get(gb, true):
			continue
		var grp := ga if ga != "torso" else gb
		shapes.append([centers[a], centers[b], _scaled_radius(sphere_defs[a]), _scaled_radius(sphere_defs[b])])
		active_shape_groups.append(grp)
	for sid in standalone_ids:
		var g := str(sphere_defs[sid].group)
		if not collidable_groups.get(g, true):
			continue
		if g == "floor":
			var px := world_pos[bone_index["pelvis"]].x if bone_index.has("pelvis") else 0.0
			var pz := world_pos[bone_index["pelvis"]].z if bone_index.has("pelvis") else 0.0
			var c_floor := Vector3(px, ground_plane_y - stage_jump_y - FLOOR_SPHERE_RADIUS, pz)
			shapes.append([c_floor, c_floor, FLOOR_SPHERE_RADIUS, FLOOR_SPHERE_RADIUS])
		else:
			shapes.append([centers[sid], centers[sid], _scaled_radius(sphere_defs[sid]), _scaled_radius(sphere_defs[sid])])
		active_shape_groups.append(g)
	return shapes

func _build_lower_body_colliders() -> Array:
	var lower_set := {}
	for bn in LOWER_BODY_BONES:
		lower_set[bn] = true
	var centers := PackedVector3Array()
	centers.resize(sphere_defs.size())
	for i in sphere_defs.size():
		var sp: Dictionary = sphere_defs[i]
		centers[i] = skin_xforms[sp.bone] * sp.center
	var shapes: Array = []
	for pair in connection_defs:
		var a := int(pair[0])
		var b := int(pair[1])
		var ga := str(sphere_defs[a].group)
		var gb := str(sphere_defs[b].group)
		if not collidable_groups.get(ga, true) and not collidable_groups.get(gb, true):
			continue
		if lower_set.has(sphere_defs[a].boneName) or lower_set.has(sphere_defs[b].boneName):
			shapes.append([centers[a], centers[b], _scaled_radius(sphere_defs[a]), _scaled_radius(sphere_defs[b])])
	for sid in standalone_ids:
		var g := str(sphere_defs[sid].group)
		if not collidable_groups.get(g, true):
			continue
		if lower_set.has(sphere_defs[sid].boneName):
			shapes.append([centers[sid], centers[sid], _scaled_radius(sphere_defs[sid]), _scaled_radius(sphere_defs[sid])])
	return shapes

func _transfer_sim_to_render(sim_pts: PackedVector3Array) -> PackedVector3Array:
	@warning_ignore("integer_division")
	var count := map_src_idx.size() / 3
	var out := PackedVector3Array()
	out.resize(count)
	for k in count:
		var s := k * 3
		var b := k * 4
		var a := sim_pts[map_src_idx[s]]
		var v1 := sim_pts[map_src_idx[s + 1]]
		var v2 := sim_pts[map_src_idx[s + 2]]
		var fn := (v1 - a).cross(v2 - a)
		var len_sq := fn.length_squared()
		if len_sq > 1e-12:
			fn /= sqrt(len_sq)
		else:
			fn = Vector3.UP
		out[k] = a * map_bary_dist[b] + v1 * map_bary_dist[b + 1] + v2 * map_bary_dist[b + 2] + fn * map_bary_dist[b + 3]
	return out

func _solve_cloak_bones() -> void:
	var limit_rad := deg_to_rad(CLOAK_BONE_LIMIT_ANGLE)
	for k in cloak_bone_defs.size():
		var def: Dictionary = cloak_bone_defs[k]
		var bidx: int = def.boneIndex
		var anim_pos := world_pos[bidx]
		var anim_rot := world_rot[bidx]
		cloak_bone_anim_pos[k] = anim_pos
		cloak_bone_anim_rot[k] = anim_rot
		_cloak_bone_anim_skin[k] = skin_xforms[bidx]
		if def.isRoot:
			continue
		var tri: PackedInt32Array = def.simTri
		var bry: Vector3 = def.simBary
		var i0 := tri[0]
		var i1 := tri[1]
		var i2 := tri[2]
		var from_b := _tri_basis(sim_targets[i0], sim_targets[i1], sim_targets[i2])
		var to_b := _tri_basis(sim_points[i0], sim_points[i1], sim_points[i2])
		var delta_q := (to_b * from_b.transposed()).get_rotation_quaternion().normalized()
		var angle := Quaternion.IDENTITY.angle_to(delta_q)
		if angle > limit_rad and angle > 1e-5:
			delta_q = Quaternion.IDENTITY.slerp(delta_q, limit_rad / angle)
		var after := sim_points[i0] * bry.x + sim_points[i1] * bry.y + sim_points[i2] * bry.z
		var solved_rot := (delta_q * anim_rot).normalized()
		world_pos[bidx] = after
		world_rot[bidx] = solved_rot
		var basis := Basis(solved_rot)
		skin_xforms[bidx] = Transform3D(basis, after - basis * bone_rest[bidx])

static func _xf_shapes(shapes: Array, xf: Transform3D) -> Array:
	if xf == Transform3D.IDENTITY:
		return shapes
	var out: Array = []
	out.resize(shapes.size())
	for i in shapes.size():
		var sh: Array = shapes[i]
		out[i] = [xf * (sh[0] as Vector3), xf * (sh[1] as Vector3), sh[2], sh[3]]
	return out

func _step_straps(pelvis_xf: Transform3D, dt: float, reset: bool) -> bool:
	var use_stage := stage_xf != Transform3D.IDENTITY
	var sxf_inv := stage_xf.affine_inverse() if use_stage else Transform3D.IDENTITY
	var lower_shapes := _build_lower_body_colliders()
	var lower_shapes_w := _xf_shapes(lower_shapes, stage_xf) if use_stage else lower_shapes.duplicate()
	if collidable_groups.get("floor", true):
		var pel_w := stage_xf * world_pos[bone_index["pelvis"]] if bone_index.has("pelvis") else Vector3.ZERO
		var fc_w := Vector3(pel_w.x, ground_plane_y - FLOOR_SPHERE_RADIUS, pel_w.z)
		lower_shapes_w.append([fc_w, fc_w, FLOOR_SPHERE_RADIUS, FLOOR_SPHERE_RADIUS])
	var active_shapes_w := _xf_shapes(active_shapes, stage_xf) if use_stage else active_shapes
	max_strap_angle_deg = 0.0
	for ch in strap_chains:
		var cloth: Cloth = ch.cloth
		var rest: PackedVector3Array = ch.rest
		var ids: PackedInt32Array = ch.ids
		var centers: PackedVector3Array = ch.centers
		var p_idx: int = ch.parentBone
		var parent_xf := skin_xforms[p_idx] if bone_names.size() > p_idx else pelvis_xf
		var targets := parent_xf * rest
		var targets_w := stage_xf * targets if use_stage else targets
		var anchor := Transform3D(parent_xf.basis, parent_xf * centers[0])
		var anchor_w := stage_xf * anchor if use_stage else anchor
		var use_shapes := lower_shapes_w if not ("ponytail" in str(ch.name)) else active_shapes_w
		if not cloth.step(targets_w, anchor_w, use_shapes, dt, reset):
			return false
		var pts_local := sxf_inv * cloth.points if use_stage else cloth.points
		if collidable_groups.get("floor", true):
			var fy_s := ground_plane_y - stage_jump_y + 0.005
			for si in range(STRAP_WIDTH, pts_local.size()):
				if pts_local[si].y < fy_s:
					pts_local[si].y = fy_s
		ch["local_points"] = pts_local
		var animated: Array[Transform3D] = []
		for i in ids.size():
			animated.append(Transform3D(parent_xf.basis, parent_xf * centers[i]))
		var poses := Binding.chain_poses(animated, targets, pts_local, STRAP_WIDTH, STRAP_LIMIT_ANGLE)
		if poses.size() != ids.size():
			return false
		var base_q := parent_xf.basis.get_rotation_quaternion()
		for i in ids.size():
			var bidx := ids[i]
			var q := poses[i].basis.get_rotation_quaternion().normalized()
			world_rot[bidx] = q
			world_pos[bidx] = poses[i].origin
			var basis := Basis(q)
			skin_xforms[bidx] = Transform3D(basis, world_pos[bidx] - basis * bone_rest[bidx])
			var deg := rad_to_deg(base_q.angle_to(q))
			max_strap_angle_deg = maxf(max_strap_angle_deg, deg)
	_sync_sparrow_feather_bone()
	return true

func step_rest() -> bool:
	if not _loaded:
		return false
	_build_rest_pose()
	active_shapes = _build_colliders()
	sim_targets = Binding.skin(sim_rest, sim_bones, sim_weights, skin_xforms)
	if sim_targets.is_empty():
		return false
	var pelvis_idx: int = bone_index["pelvis"]
	var pelvis_frame := Transform3D(Basis(world_rot[pelvis_idx]), world_pos[pelvis_idx])
	if not cloak_cloth.step(sim_targets, pelvis_frame, active_shapes, 1.0 / 60.0, true):
		return false
	sim_points = cloak_cloth.points
	cloak_targets = _transfer_sim_to_render(sim_targets)
	cloak_points = _transfer_sim_to_render(sim_points)
	cloak_target_normals = compute_normals(cloak_targets, cloak_section.indices)
	cloak_normals = compute_normals(cloak_points, cloak_section.indices)
	_solve_cloak_bones()
	_sync_sparrow_feather_bone()
	_measure_offsets()
	return true

func step(clip_key: String, time: float, dt: float, reset: bool, enable_straps := true, mapping_mode := MODE_SURFACE) -> bool:
	if not _loaded or not motion.clips.has(clip_key):
		return false
	var t0 := Time.get_ticks_usec()
	_build_skeleton_pose(clip_key, time)
	active_shapes = _build_colliders()
	sim_targets = Binding.skin(sim_rest, sim_bones, sim_weights, skin_xforms)
	if sim_targets.is_empty():
		last_error = "Failed to skin SimMesh targets"
		return false
	var pelvis_idx: int = bone_index["pelvis"]
	var pelvis_xf := skin_xforms[pelvis_idx]
	var pelvis_frame := Transform3D(Basis(world_rot[pelvis_idx]), world_pos[pelvis_idx])
	var use_stage := stage_xf != Transform3D.IDENTITY
	var sxf_inv := stage_xf.affine_inverse() if use_stage else Transform3D.IDENTITY
	var sim_targets_w := stage_xf * sim_targets if use_stage else sim_targets
	var shapes_w := _xf_shapes(active_shapes, stage_xf) if use_stage else active_shapes
	var solver_frame := pelvis_frame
	if use_stage:
		var wdr := clampf(float(sim_settings.get("worldDampingRotation", 0.0)), 0.0, 1.0)
		var wdl := clampf(float(sim_settings.get("worldDampingLocation", 0.0)), 0.0, 1.0)
		var damp_xf := Transform3D(Basis(Vector3.UP, stage_yaw * wdr), Vector3(0.0, stage_jump_y * wdl, 0.0))
		solver_frame = damp_xf * pelvis_frame

	if not cloak_cloth.step(sim_targets_w, solver_frame, shapes_w, dt, reset):
		last_error = "EzClothSolver step failed"
		return false
	sim_points = sxf_inv * cloak_cloth.points if use_stage else cloak_cloth.points
	if collidable_groups.get("floor", true):
		var floor_y_l := ground_plane_y - stage_jump_y + maxf(0.005, float(sim_settings.get("particleRadius", 0.8)) * 0.01)
		for i in sim_points.size():
			if sim_alpha[i] > FIXED_ALPHA_THRESHOLD and sim_travel_cm[i] > 0.0 and sim_points[i].y < floor_y_l:
				sim_points[i].y = floor_y_l
	var t1 := Time.get_ticks_usec()
	sim_solve_ms = float(t1 - t0) * 0.001

	surface_map_ms = 0.0
	if mapping_mode == MODE_SURFACE or mapping_mode == MODE_BOTH:
		var ts0 := Time.get_ticks_usec()
		cloak_points = _transfer_sim_to_render(sim_points)
		cloak_normals = compute_normals(cloak_points, cloak_section.indices)
		surface_map_ms = float(Time.get_ticks_usec() - ts0) * 0.001
		cloak_targets = _transfer_sim_to_render(sim_targets)
		cloak_target_normals = compute_normals(cloak_targets, cloak_section.indices)

	bone_map_ms = 0.0
	if mapping_mode == MODE_BONE or mapping_mode == MODE_BOTH:
		var tb0 := Time.get_ticks_usec()
		_solve_cloak_bones()
		bone_map_ms = float(Time.get_ticks_usec() - tb0) * 0.001

	straps_ms = 0.0
	if enable_straps and not strap_chains.is_empty():
		var tst0 := Time.get_ticks_usec()
		if not _step_straps(pelvis_xf, dt, reset):
			last_error = "Strap EzCloth step failed"
			return false
		straps_ms = float(Time.get_ticks_usec() - tst0) * 0.001
	else:
		max_strap_angle_deg = 0.0

	if mapping_mode == MODE_SIM_ONLY:
		solve_ms = sim_solve_ms + straps_ms
	elif mapping_mode == MODE_BONE:
		solve_ms = sim_solve_ms + bone_map_ms + straps_ms
	else:
		solve_ms = sim_solve_ms + surface_map_ms + straps_ms
	_measure_offsets(mapping_mode == MODE_SURFACE or mapping_mode == MODE_BOTH)
	return true

func evaluate_bone_cloak_comparison() -> PackedVector3Array:
	var bone_pts := Binding.skin(cloak_section.vertices, cloak_bone_skin_bones, cloak_bone_skin_weights, skin_xforms)
	if bone_pts.is_empty():
		bone_peak_offset_m = 0.0
		bone_vs_surface_rms_m = 0.0
		bone_vs_surface_max_m = 0.0
		return bone_pts
	var sum_sq := 0.0
	var max_diff := 0.0
	var b_peak := 0.0
	var count := bone_pts.size()
	for i in count:
		var bp := bone_pts[i]
		if cloak_targets.size() == count:
			b_peak = maxf(b_peak, bp.distance_to(cloak_targets[i]))
		if cloak_points.size() == count:
			var d := bp.distance_to(cloak_points[i])
			sum_sq += d * d
			max_diff = maxf(max_diff, d)
	bone_peak_offset_m = b_peak
	bone_vs_surface_rms_m = sqrt(sum_sq / maxf(1.0, float(count)))
	bone_vs_surface_max_m = max_diff
	return bone_pts

func _measure_offsets(include_render := true) -> void:
	var s_peak := 0.0
	for i in sim_points.size():
		s_peak = maxf(s_peak, sim_points[i].distance_to(sim_targets[i]))
	sim_peak_offset_m = s_peak
	if include_render and cloak_points.size() == cloak_targets.size():
		var c_peak := 0.0
		for i in cloak_points.size():
			c_peak = maxf(c_peak, cloak_points[i].distance_to(cloak_targets[i]))
		peak_offset_m = c_peak

func apply_to_skeleton(skeleton: Skeleton3D, use_sim_cloak_bones := true) -> void:
	var cloak_map := {}
	if not use_sim_cloak_bones:
		for k in cloak_bone_defs.size():
			cloak_map[cloak_bone_defs[k].boneIndex] = k
	for i in bone_names.size():
		var pos := world_pos[i]
		var rot := world_rot[i]
		if cloak_map.has(i):
			var k: int = cloak_map[i]
			pos = cloak_bone_anim_pos[k]
			rot = cloak_bone_anim_rot[k]
		var par := bone_parents[i]
		if par == -1:
			skeleton.set_bone_pose_position(i, pos)
			skeleton.set_bone_pose_rotation(i, rot)
		else:
			var p_pos := world_pos[par]
			var p_rot := world_rot[par]
			if cloak_map.has(par):
				var pk: int = cloak_map[par]
				p_pos = cloak_bone_anim_pos[pk]
				p_rot = cloak_bone_anim_rot[pk]
			var par_inv := p_rot.inverse()
			skeleton.set_bone_pose_position(i, par_inv * (pos - p_pos))
			skeleton.set_bone_pose_rotation(i, (par_inv * rot).normalized())
