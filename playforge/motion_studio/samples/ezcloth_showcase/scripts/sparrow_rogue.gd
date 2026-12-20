extends RefCounted

const Cloth = preload("cloth.gd")
const Binding = preload("binding.gd")
const OdaMotion = preload("res://core/oda_motion.gd")

const MODE_SURFACE := 0
const MODE_BONE := 1
const MODE_BOTH := 2

const SIM_PHASE_P_PROJECT := 0
const SIM_PHASE_P_SPRINGS := 1
const SIM_XPBD_SOFT := 2
const SIM_BONE_CHAIN := 3

const SIM_METHOD_LABELS := [
	"Phase P + Project (Default)",
	"Phase P Pure Springs",
	"XPBD Soft",
	"Bone Chain (Kawaii)",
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
const STRAP_LIMIT_ANGLE := 70.0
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
var _kawaii_pos := PackedVector3Array()
var _kawaii_prev := PackedVector3Array()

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
var collider_radius_scale := 1.0

# Secondary strap chains (front skirt straps / ponytail)
var strap_chains: Array[Dictionary] = []

# Per-frame simulation state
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

func load_character(json_path: String, motion_path: String) -> bool:
	_loaded = false
	last_error = ""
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
	var next_motion := OdaMotion.new()
	if not next_motion.read_file(motion_path):
		last_error = "Cannot load ODA motion JSON: " + motion_path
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
	sim_settings = default_settings.duplicate(true)
	simulation_method = int(sim_settings.get("simulationMethod", SIM_PHASE_P_PROJECT))
	for grp in COLLIDABLE_GROUP_ORDER:
		collidable_groups[grp] = true
	collider_radius_scale = 1.0

	if not reconfigure_cloak_alpha():
		last_error = "EzClothPhaseP failed to configure SimMesh (native build missing?)"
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
	_kawaii_pos.resize(cloak_bone_defs.size())
	_kawaii_prev.resize(cloak_bone_defs.size())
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

func apply_live_settings(patch: Dictionary, reconfigure_needed := false) -> bool:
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
	simulation_method = clampi(method, SIM_PHASE_P_PROJECT, SIM_BONE_CHAIN)
	sim_settings["simulationMethod"] = simulation_method
	if simulation_method <= SIM_XPBD_SOFT:
		return apply_live_settings({"simulationMethod": simulation_method}, false)
	return true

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
	sim_settings = next_sim
	simulation_method = clampi(int(data.get("simulationMethod", sim_settings.get("simulationMethod", 0))), 0, SIM_BONE_CHAIN)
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

func _configure_straps() -> bool:
	strap_chains.clear()
	for c_var in manifest.strapChains:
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
		var side := axis.cross(Vector3.BACK if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized() * STRAP_HALF_WIDTH
		var rest := PackedVector3Array()
		var alpha := PackedFloat32Array()
		var travel := PackedFloat32Array()
		var rows := centers.size()
		for r in rows:
			rest.append_array([centers[r] - side, centers[r], centers[r] + side])
			var t := float(r) / float(rows - 1)
			var w := 0.0 if r == 0 else clampf(remap(t, 0.0, 0.5, 0.0, 1.0), 0.0, 1.0)
			alpha.append_array([w, w, w])
			var tr := 0.0 if r == 0 else 28.0 * t
			travel.append_array([tr, tr, tr])
		var strap_settings := {
			"gravity": {"x": 0.0, "y": 0.0, "z": -740.0},
			"standardStiffness": 0.85,
			"stretchStiffness": 0.65,
			"bendStiffness": 0.14,
			"enableStretch": true,
			"enableBend": true,
			"damping": 0.08,
			"stiffness": 0.015,
			"worldDampingLocation": 0.25,
			"worldDampingRotation": 0.25,
			"allowedStretch": 0.08,
			"particleRadius": 1.2,
			"particleFriction": 0.22,
			"fixedVertexAlpha": 10,
			"subSteps": 3,
			"targetFramerate": 60,
			"useFixedTimeStep": true,
			"railWidth": STRAP_WIDTH,
			"travelCm": travel,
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

func _step_bone_chain_kawaii(dt: float, reset: bool) -> void:
	var damp := clampf(float(sim_settings.get("damping", 0.035)), 0.0, 0.9)
	var stiff := clampf(float(sim_settings.get("stiffness", 0.02)) * 8.0, 0.0, 0.85)
	var g_dict: Dictionary = sim_settings.get("gravity", {"z": -920.0})
	var gravity := Vector3(float(g_dict.get("x", 0.0)), float(g_dict.get("z", -920.0)), float(g_dict.get("y", 0.0))) * 0.01
	var p_rad := clampf(float(sim_settings.get("particleRadius", 1.6)) * 0.01, 0.0, 0.12)
	var limit_rad := deg_to_rad(CLOAK_BONE_LIMIT_ANGLE)

	for k in cloak_bone_defs.size():
		var def: Dictionary = cloak_bone_defs[k]
		var bidx: int = def.boneIndex
		var pidx: int = def.parent
		var anim_pos := world_pos[bidx]
		var anim_rot := world_rot[bidx]
		cloak_bone_anim_pos[k] = anim_pos
		cloak_bone_anim_rot[k] = anim_rot
		_cloak_bone_anim_skin[k] = skin_xforms[bidx]
		if reset or def.isRoot:
			_kawaii_pos[k] = anim_pos
			_kawaii_prev[k] = anim_pos
			continue
		var p_cur := _kawaii_pos[k]
		var vel := (p_cur - _kawaii_prev[k]) * (1.0 - damp)
		var next_p := p_cur + vel + gravity * (dt * dt)
		# Soft return pull toward animated target pose
		next_p = next_p.lerp(anim_pos, stiff)
		# Keep bone length fixed to parent bone
		var par_pos := world_pos[pidx]
		var rest_len := bone_rest[bidx].distance_to(bone_rest[pidx])
		if rest_len > 1e-4:
			var seg := next_p - par_pos
			var target_dir := (anim_pos - world_pos[pidx]).normalized()
			var dir := seg.normalized() if seg.length_squared() > 1e-8 else target_dir
			var ang := target_dir.angle_to(dir)
			if ang > limit_rad and ang > 1e-5:
				dir = target_dir.slerp(dir, limit_rad / ang)
			next_p = par_pos + dir * rest_len
		# Collide bone joint against active tapered capsules
		for shape in active_shapes:
			var a: Vector3 = shape[0]
			var b: Vector3 = shape[1]
			var ra: float = shape[2]
			var rb: float = shape[3]
			var ab := b - a
			var sq := ab.length_squared()
			var t := 0.0 if sq < 1e-8 else clampf((next_p - a).dot(ab) / sq, 0.0, 1.0)
			var c := a + ab * t
			var r := lerpf(ra, rb, t) + p_rad
			var diff := next_p - c
			var d_sq := diff.length_squared()
			if d_sq < r * r:
				var d := sqrt(maxf(d_sq, 1e-10))
				next_p = c + (diff / d if d > 1e-5 else Vector3.BACK) * r
		_kawaii_prev[k] = p_cur
		_kawaii_pos[k] = next_p
		var rest_dir := (bone_rest[bidx] - bone_rest[pidx]).normalized()
		var cur_dir := (next_p - par_pos).normalized() if rest_len > 1e-4 else rest_dir
		var solved_rot := (Quaternion(rest_dir, cur_dir) * world_rot[pidx]).normalized()
		world_pos[bidx] = next_p
		world_rot[bidx] = solved_rot
		var basis := Basis(solved_rot)
		skin_xforms[bidx] = Transform3D(basis, next_p - basis * bone_rest[bidx])

func _step_straps(pelvis_xf: Transform3D, dt: float, reset: bool) -> bool:
	var lower_shapes := _build_lower_body_colliders()
	max_strap_angle_deg = 0.0
	for ch in strap_chains:
		var cloth: Cloth = ch.cloth
		var rest: PackedVector3Array = ch.rest
		var ids: PackedInt32Array = ch.ids
		var centers: PackedVector3Array = ch.centers
		var p_idx: int = ch.parentBone
		var parent_xf := skin_xforms[p_idx] if bone_names.size() > p_idx else pelvis_xf
		var targets := parent_xf * rest
		var anchor := Transform3D(parent_xf.basis, parent_xf * centers[0])
		var use_shapes := lower_shapes if ch.name != "ponytail" else active_shapes
		if not cloth.step(targets, anchor, use_shapes, dt, reset):
			return false
		var animated: Array[Transform3D] = []
		for i in ids.size():
			animated.append(Transform3D(parent_xf.basis, parent_xf * centers[i]))
		var poses := Binding.chain_poses(animated, targets, cloth.points, STRAP_WIDTH, STRAP_LIMIT_ANGLE)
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
	for k in cloak_bone_defs.size():
		_kawaii_pos[k] = world_pos[cloak_bone_defs[k].boneIndex]
		_kawaii_prev[k] = _kawaii_pos[k]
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

	if simulation_method == SIM_BONE_CHAIN:
		_step_bone_chain_kawaii(dt, reset)
		sim_points = sim_targets.duplicate()
		var t1k := Time.get_ticks_usec()
		sim_solve_ms = float(t1k - t0) * 0.001
		bone_map_ms = 0.005
		surface_map_ms = 0.0
		if mapping_mode == MODE_SURFACE or mapping_mode == MODE_BOTH:
			var ts0k := Time.get_ticks_usec()
			cloak_points = Binding.skin(cloak_section.vertices, cloak_bone_skin_bones, cloak_bone_skin_weights, skin_xforms)
			cloak_normals = compute_normals(cloak_points, cloak_section.indices)
			cloak_targets = _transfer_sim_to_render(sim_targets)
			cloak_target_normals = compute_normals(cloak_targets, cloak_section.indices)
			surface_map_ms = float(Time.get_ticks_usec() - ts0k) * 0.001
	else:
		if not cloak_cloth.step(sim_targets, pelvis_frame, active_shapes, dt, reset):
			last_error = "EzClothPhaseP step failed"
			return false
		sim_points = cloak_cloth.points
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

	if mapping_mode == MODE_BONE:
		solve_ms = sim_solve_ms + bone_map_ms + straps_ms
	else:
		solve_ms = sim_solve_ms + surface_map_ms + straps_ms
	_measure_offsets(mapping_mode != MODE_BONE)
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
