extends RefCounted

# EzCloth (btCloth::Spring architecture) simMesh -> Skeleton3D bone solver.
# Runs Verlet integration + StandardLink (structural/lateral/shear) + StretchLink
# (anchor tether) + BendLink (curvature) + DistanceLink (Local Range + outward
# face supporting-plane constraint) + head/torso capsule colliders in Head-local
# space, then maps solved simMesh segments directly back to Skeleton3D hair bones.

enum Zone { FRONT_BANG = 0, SIDE_HAIR = 1, PONYTAIL = 2, TACHY_HAIR = 3 }

const EVE_BANG_PREFIXES := [
	"EzHair_Side_R",
	"EzHair_Bang_R2",
	"EzHair_Bang_R1",
	"EzHair_Bang_CR",
	"EzHair_Bang_CL",
	"EzHair_Bang_L1",
	"EzHair_Bang_L2",
	"EzHair_Side_L",
]

const EVE_TAIL_PREFIXES := [
	"Ab-TL-HairB",
	"EzTail_L_",
	"EzTail_R_",
	"EzTail_Outer_",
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
		"bang_bend_stiffness": 0.86,
		"bang_max_bend_deg": 10.0,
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
		"bang_bend_stiffness": 0.78,
		"bang_max_bend_deg": 12.0,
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
		"bang_bend_stiffness": 0.86,
		"bang_max_bend_deg": 10.0,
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
		"bang_bend_stiffness": 0.96,
		"bang_max_bend_deg": 4.0,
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
		"bang_bend_stiffness": 0.84,
		"bang_max_bend_deg": 11.0,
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
	"face_clearance_mm": 1.5,
	"gravity_scale": 1.05,
	"bang_bend_stiffness": 0.86,
	"bang_max_bend_deg": 10.0,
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

# Flat btCloth particle buffers (in Head-local space).
var p_pos := PackedVector3Array()
var p_prev := PackedVector3Array()
var p_rest := PackedVector3Array()
var p_norm := PackedVector3Array()
var p_support := PackedFloat32Array()
var p_inv_mass := PackedFloat32Array()
var p_max_dist := PackedFloat32Array()
var p_sheet := PackedInt32Array()
var p_row := PackedInt32Array()
var p_strand_id := PackedInt32Array()
var p_zone := PackedInt32Array()

# btCloth spring links.
var standard_links: Array[Dictionary] = [] # {a, b, len, lateral}
var stretch_links: Array[Dictionary] = []  # {anchor, idx, max_len}
var bend_links: Array[Dictionary] = []     # {a, b, len}
var strands: Array[Dictionary] = []        # {name, sheet, particles, bones, rest_locals, rest_dirs}

# Debug wireframe visualization (world space, top_level).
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
	_debug_mat.no_depth_test = true
	debug_mesh.mesh = _imm
	debug_mesh.material_override = _debug_mat
	debug_mesh.top_level = true
	debug_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	debug_mesh.visible = false

func _clear_data() -> void:
	p_pos.clear()
	p_prev.clear()
	p_rest.clear()
	p_norm.clear()
	p_support.clear()
	p_inv_mass.clear()
	p_max_dist.clear()
	p_sheet.clear()
	p_row.clear()
	p_strand_id.clear()
	p_zone.clear()
	_live_arm_capsules.clear()
	_live_arm_spheres.clear()
	standard_links.clear()
	stretch_links.clear()
	bend_links.clear()
	strands.clear()
	_total_bones = 0
	_min_gap_seen = INF
	_peak_seen = 0.0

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

func _add_strand(prefix: String, sheet: int, bone_indices: Array[int], skin: PackedVector3Array, max_tip_range: float, add_virtual_tip: bool, zone: int = Zone.TACHY_HAIR) -> int:
	if bone_indices.is_empty():
		return -1
	var rest_locals: Array[Transform3D] = []
	var pts: Array[Vector3] = []
	for bi in bone_indices:
		var rl := _head_rest_inv * rig.get_bone_global_rest(bi)
		rest_locals.append(rl)
		pts.append(rl.origin)
	if add_virtual_tip:
		var tip_dir := Vector3.DOWN
		if pts.size() >= 2:
			tip_dir = (pts[-1] - pts[-2]).normalized()
			var seg_len := clampf(pts[-2].distance_to(pts[-1]), 0.025, 0.14)
			pts.append(pts[-1] + tip_dir * seg_len)
		else:
			pts.append(pts[-1] + Vector3.DOWN * 0.04)

	var p_ids: Array[int] = []
	var count := pts.size()
	var base_clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)
	for k in count:
		var p := pts[k]
		var n := (p - _face_center_local).normalized()
		if n.is_zero_approx():
			n = Vector3.BACK
		var sup := _support_along(skin, n)
		var t := float(k) / float(maxi(count - 1, 1))
		var max_d := 0.0 if k == 0 else max_tip_range * pow(t, 0.85)
		if k > 0:
			p += n * maxf(0.0, sup + base_clearance - p.dot(n))
		var im := 0.0 if k == 0 else (0.65 + 0.55 * t)
		if zone == Zone.SIDE_HAIR:
			im = 0.0 if k <= 2 else 0.55
			max_d = 0.0 if k <= 2 else max_tip_range
		elif zone == Zone.FRONT_BANG:
			if k == 0: im = 0.0
			elif k == 1: im = 0.20
			elif k == 2: im = 0.55
			else: im = 0.90
		var idx := p_pos.size()
		p_pos.append(p)
		p_prev.append(p)
		p_rest.append(p)
		p_norm.append(n)
		p_support.append(sup)
		p_inv_mass.append(im)
		p_max_dist.append(max_d)
		p_sheet.append(sheet)
		p_row.append(k)
		p_strand_id.append(strands.size())
		p_zone.append(zone)
		p_ids.append(idx)

	# Structural, tether (StretchLink), and skip-one bend links.
	var anchor := p_ids[0]
	var cum_len := 0.0
	var seg_lens: Array[float] = []
	for k in range(1, count):
		var seg := p_rest[p_ids[k - 1]].distance_to(p_rest[p_ids[k]])
		seg_lens.append(seg)
		cum_len += seg
		standard_links.append({"a": p_ids[k - 1], "b": p_ids[k], "len": seg, "lateral": false})
		stretch_links.append({"anchor": anchor, "idx": p_ids[k], "max_len": cum_len * 1.08})
		if k >= 2:
			var blen := p_rest[p_ids[k - 2]].distance_to(p_rest[p_ids[k]])
			bend_links.append({"a": p_ids[k - 2], "b": p_ids[k], "len": blen})

	var rest_dirs: Array[Vector3] = []
	for k in bone_indices.size():
		rest_dirs.append((p_rest[p_ids[k + 1]] - p_rest[p_ids[k]]).normalized())

	strands.append({
		"name": prefix,
		"sheet": sheet,
		"zone": zone,
		"particles": p_ids,
		"bones": bone_indices,
		"rest_locals": rest_locals,
		"rest_dirs": rest_dirs,
		"seg_lens": seg_lens,
	})
	_total_bones += bone_indices.size()
	return strands.size() - 1

func _couple_sheet_ordered(strand_indices: Array[int], add_shear: bool) -> void:
	for s in range(strand_indices.size() - 1):
		var sa: Array = strands[strand_indices[s]].particles
		var sb: Array = strands[strand_indices[s + 1]].particles
		var rows := mini(sa.size(), sb.size())
		for r in range(1, rows):
			var len_lat := p_rest[sa[r]].distance_to(p_rest[sb[r]])
			standard_links.append({"a": sa[r], "b": sb[r], "len": len_lat, "lateral": true})
			if add_shear and r + 1 < rows:
				standard_links.append({"a": sa[r], "b": sb[r + 1], "len": p_rest[sa[r]].distance_to(p_rest[sb[r + 1]]), "lateral": true})
				standard_links.append({"a": sa[r + 1], "b": sb[r], "len": p_rest[sa[r + 1]].distance_to(p_rest[sb[r]]), "lateral": true})

func _couple_sheet_spatial(strand_indices: Array[int], max_dist: float) -> void:
	var seen := {}
	for i in strand_indices.size():
		var sa: Array = strands[strand_indices[i]].particles
		for j in range(i + 1, strand_indices.size()):
			var sb: Array = strands[strand_indices[j]].particles
			for ra in range(1, sa.size()):
				var pa: int = sa[ra]
				var best_pb := -1
				var best_d := max_dist
				for rb in range(1, sb.size()):
					var pb: int = sb[rb]
					var d := p_rest[pa].distance_to(p_rest[pb])
					if d < best_d:
						best_d = d
						best_pb = pb
				if best_pb >= 0:
					var key := Vector2i(mini(pa, best_pb), maxi(pa, best_pb))
					if not seen.has(key):
						seen[key] = true
						standard_links.append({"a": pa, "b": best_pb, "len": best_d, "lateral": true})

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

func setup_eve(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	_cache_body_bones()
	source_label = "eve"
	var skin := _compute_face_planes(face)

	# Sheet 0: 8 planted EzHair_* bangs/side-lock chains (24 bones, 32 particles).
	var bang_strands: Array[int] = []
	for prefix in EVE_BANG_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			var is_side: bool = "Side_" in prefix
			var mrange := 0.014 if is_side else 0.024
			var zkind := Zone.SIDE_HAIR if is_side else Zone.FRONT_BANG
			bang_strands.append(_add_strand(prefix, 0, bones, skin, mrange, true, zkind))
	_couple_sheet_ordered(bang_strands, true)

	# Sheet 1: Multi-chain ponytail (native 9-bone core + L/R/Outer 7-bone chains = 30 bones, 34 particles).
	var tail_strands: Array[int] = []
	for tprefix in EVE_TAIL_PREFIXES:
		var tbones := _find_chain_bones(tprefix)
		if tbones.size() >= 2:
			tail_strands.append(_add_strand(tprefix, 1, tbones, skin, 0.38, true, Zone.PONYTAIL))
	if tail_strands.size() >= 2:
		_couple_sheet_spatial(tail_strands, 0.16)
	print("EZCLOTH eve particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " strands=", strands.size(), " tail_chains=", tail_strands.size())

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
			tach_strands.append(_add_strand(prefix, 0, bones, skin, 0.22, true, Zone.TACHY_HAIR))
	_couple_sheet_spatial(tach_strands, 0.125)
	print("EZCLOTH tachy particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " strands=", strands.size())

func apply_preset(preset_name: String) -> void:
	if not PRESETS.has(preset_name):
		return
	var p: Dictionary = PRESETS[preset_name]
	for k in p:
		params[k] = p[k]
	_active_preset = preset_name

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

func tick(head_world: Transform3D, dt: float) -> void:
	if not rig or head_bone < 0 or p_pos.is_empty():
		return
	if dt <= 0.0:
		return
	var _t0 := Time.get_ticks_usec()
	_clock += dt
	var grav_local := head_world.basis.inverse() * (Vector3.DOWN * 9.81)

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
	# Rotational head-turn inertia so hair whips naturally when the head turns.
	# Lock side-hair roots/mids and soften front bangs so fast head turns never peel the hairline.
	var inv_rot: Basis = head_world.basis.inverse() * previous.basis
	var q_rot: Quaternion = inv_rot.get_rotation_quaternion().normalized()
	if q_rot.get_angle() < 0.85:
		for i in count:
			if p_inv_mass[i] <= 0.0:
				continue
			var zi: int = p_zone[i]
			if zi == Zone.SIDE_HAIR and p_row[i] <= 2:
				continue
			var rw := clampf(float(p_row[i]) / 3.0, 0.25, 1.0)
			var gain := 0.25 if (zi == Zone.FRONT_BANG or zi == Zone.SIDE_HAIR) else 0.80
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
	if _l_uarm_bone >= 0:
		var lu := head_inv * rig.get_bone_global_pose(_l_uarm_bone).origin
		_live_arm_spheres.append({"c": lu, "r": 0.088})
		if _l_farm_bone >= 0:
			var lf := head_inv * rig.get_bone_global_pose(_l_farm_bone).origin
			_live_arm_capsules.append({"a": lu, "b": lf, "r": 0.068})
			if _l_hand_bone >= 0:
				var lh := head_inv * rig.get_bone_global_pose(_l_hand_bone).origin
				_live_arm_capsules.append({"a": lf, "b": lh, "r": 0.056})
				_live_arm_spheres.append({"c": lh, "r": 0.052})
	if _r_uarm_bone >= 0:
		var ru := head_inv * rig.get_bone_global_pose(_r_uarm_bone).origin
		_live_arm_spheres.append({"c": ru, "r": 0.088})
		if _r_farm_bone >= 0:
			var rf := head_inv * rig.get_bone_global_pose(_r_farm_bone).origin
			_live_arm_capsules.append({"a": ru, "b": rf, "r": 0.068})
			if _r_hand_bone >= 0:
				var rh := head_inv * rig.get_bone_global_pose(_r_hand_bone).origin
				_live_arm_capsules.append({"a": rf, "b": rh, "r": 0.056})
				_live_arm_spheres.append({"c": rh, "r": 0.052})

	var speed := (head_world.origin - previous.origin) / dt
	var accel_local := head_world.basis.inverse() * ((last_speed - speed) / dt).limit_length(42.0)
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
	var damp := clampf(float(params.damping), 0.004, 0.70)
	var step_keep := pow(1.0 - damp, 1.0 / float(substeps))
	var stiff := clampf(float(params.stiffness), 0.05, 1.0)
	var lat_stiff := clampf(float(params.lateral_stiffness), 0.0, 1.0)
	var bend_stiff := clampf(float(params.bend_stiffness), 0.0, 1.0)
	var stretch_stiff := clampf(float(params.stretch_stiffness), 0.0, 1.0)
	var range_scale := maxf(0.05, float(params.local_range_scale))
	var range_stiff := clampf(float(params.local_range_stiffness), 0.0, 1.0)
	var clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)
	var grav_scale := float(params.gravity_scale)
	var bang_bend := clampf(float(params.get("bang_bend_stiffness", 0.86)), 0.10, 1.0)
	var bang_max_rad := deg_to_rad(clampf(float(params.get("bang_max_bend_deg", 10.0)), 1.0, 30.0))
	var side_scale := clampf(float(params.get("side_wisp_scale", 0.45)), 0.0, 1.0)

	# Linear inertia + subtle rest gravity bias.
	var base_force := accel_local * 1.35 + grav_delta * 0.75 + grav_local * ((grav_scale - 1.0) * 0.45)

	for _s in substeps:
		# 1. Verlet Integration (btCloth::Integrate) + Local Range elastic return + travelling wind wave.
		for i in count:
			var im := p_inv_mass[i]
			if im <= 0.0:
				continue
			var z_i: int = p_zone[i]
			var is_eve_bangs: bool = (z_i == Zone.FRONT_BANG)
			var is_side: bool = (z_i == Zone.SIDE_HAIR)
			var is_ponytail: bool = (z_i == Zone.PONYTAIL)
			var row_i: int = p_row[i]
			var phase := _clock * wfreq - float(row_i) * 0.65 + float(p_strand_id[i]) * 1.17
			var wind_i := Vector3.ZERO
			if w_str > 0.005:
				var w_wave := maxf(0.0, 0.72 + gust_amp * (0.65 * sin(phase) + 0.35 * cos(phase * 1.73)))
				var w_mult := (0.14 * side_scale) if is_side else (0.18 if is_eve_bangs else (0.85 if (is_ponytail and row_i <= 2) else 1.0))
				wind_i = (wdir_l * w_wave + wside_l * (0.28 * gust_amp * sin(phase * 1.29))) * (w_str * 9.2 * w_mult)
			elif range_stiff < 0.20:
				var fl_mult := (0.20 * side_scale) if is_side else (0.30 if is_eve_bangs else 1.0)
				wind_i = wside_l * (0.22 * fl_mult * (1.0 - range_stiff / 0.20) * sin(_clock * 2.4 + float(p_strand_id[i]) * 1.3 - float(row_i) * 0.5))
			var hang_k := 0.10 if is_ponytail else (0.02 if is_side else (0.04 if is_eve_bangs else 0.08))
			var hang := grav_local * (hang_k * grav_scale)
			var total_force_i := base_force + hang + wind_i
			var restore_k := range_stiff * 90.0
			if is_side:
				restore_k = maxf(range_stiff, 0.40) * 150.0
			elif is_eve_bangs:
				restore_k = maxf(range_stiff, 0.34 if row_i == 1 else 0.22) * 150.0
			elif is_ponytail and row_i == 1:
				restore_k = maxf(range_stiff * 90.0, 95.0)
			elif is_ponytail and row_i == 2:
				restore_k = maxf(range_stiff * 90.0, 28.0)
			elif source_label == "tachy" and row_i == 1:
				restore_k = maxf(range_stiff, 0.16) * 95.0
			var cur := p_pos[i]
			var vel := (cur - p_prev[i]) * step_keep
			var restore := (p_rest[i] - cur) * restore_k
			var next := cur + vel + (total_force_i * im + restore) * sub_dt2
			p_prev[i] = cur
			p_pos[i] = next

		# 2. Spring Constraint Iterations (btCloth::Spring::Run).
		for _it in iters:
			# StandardLink (structural + lateral/shear coupling).
			for lk in standard_links:
				var a: int = lk.a
				var b: int = lk.b
				var ima := p_inv_mass[a]
				var imb := p_inv_mass[b]
				var sum_im := ima + imb
				if sum_im <= 0.0:
					continue
				var k := stiff
				if lk.lateral:
					var za: int = p_zone[a]
					var zb: int = p_zone[b]
					if za == Zone.SIDE_HAIR or zb == Zone.SIDE_HAIR:
						continue # Never let front bangs tug side hair off the temple.
					elif za == Zone.FRONT_BANG and zb == Zone.FRONT_BANG:
						k = maxf(lat_stiff, bang_bend * 0.78)
					elif za == Zone.PONYTAIL and zb == Zone.PONYTAIL:
						k = lat_stiff * 0.65
					else:
						k = lat_stiff
				if k <= 0.001:
					continue
				var d := p_pos[b] - p_pos[a]
				var dl := d.length()
				if dl < 0.00001:
					continue
				var corr := (d / dl) * ((dl - float(lk.len)) * k / sum_im)
				p_pos[a] += corr * ima
				p_pos[b] -= corr * imb

			# BendLink (skip-one curvature resistance).
			for bl in bend_links:
				var a: int = bl.a
				var b: int = bl.b
				var ima := p_inv_mass[a]
				var imb := p_inv_mass[b]
				var sum_im := ima + imb
				if sum_im <= 0.0:
					continue
				var bk := maxf(bend_stiff, bang_bend) if (p_zone[a] == Zone.FRONT_BANG or p_zone[b] == Zone.FRONT_BANG) else bend_stiff
				if bk <= 0.001:
					continue
				var d := p_pos[b] - p_pos[a]
				var dl := d.length()
				if dl < 0.00001:
					continue
				var corr := (d / dl) * ((dl - float(bl.len)) * bk * 0.5 / sum_im)
				p_pos[a] += corr * ima
				p_pos[b] -= corr * imb

			# StretchLink (anchor tether preventing runaway elongation).
			if stretch_stiff > 0.001:
				for sl in stretch_links:
					var idx: int = sl.idx
					var d := p_pos[idx] - p_pos[sl.anchor]
					var dl := d.length()
					var max_l: float = sl.max_len
					if dl > max_l and dl > 0.00001:
						p_pos[idx] -= (d / dl) * ((dl - max_l) * stretch_stiff)

		# 2b. Smooth anti-kink bend-cone projection for front bangs & temple lock for side hair.
		for st in strands:
			var sz: int = int(st.zone)
			if sz != Zone.FRONT_BANG and sz != Zone.SIDE_HAIR:
				continue
			var p_ids: Array = st.particles
			var rdirs: Array = st.rest_dirs
			var slens: Array = st.seg_lens
			if sz == Zone.SIDE_HAIR:
				for k in range(mini(3, p_ids.size())):
					p_pos[p_ids[k]] = p_rest[p_ids[k]]
					p_prev[p_ids[k]] = p_rest[p_ids[k]]
				if p_ids.size() >= 4 and rdirs.size() >= 3:
					var tip_id: int = p_ids[3]
					var base_id: int = p_ids[2]
					var d_tip := _clamp_dir_cone(p_pos[tip_id] - p_pos[base_id], rdirs[2], deg_to_rad(12.0 * side_scale))
					var cand := p_pos[base_id] + d_tip * float(slens[2])
					p_pos[tip_id] = p_rest[tip_id] + (cand - p_rest[tip_id]).limit_length(0.014 * side_scale)
			else:
				var acc_q := Quaternion.IDENTITY
				for k in range(rdirs.size()):
					var pa: int = p_ids[k]
					var pb: int = p_ids[k + 1]
					var rd: Vector3 = rdirs[k]
					var d_cur := p_pos[pb] - p_pos[pa]
					if k == 0:
						d_cur = _clamp_dir_cone(d_cur, rd, bang_max_rad * 0.30)
					elif k == 1:
						d_cur = _clamp_dir_cone(d_cur, acc_q * rd, bang_max_rad * 0.55)
						d_cur = _clamp_dir_cone(d_cur, rd, bang_max_rad * 0.80)
					else:
						d_cur = _clamp_dir_cone(d_cur, acc_q * rd, bang_max_rad * 0.75)
						d_cur = _clamp_dir_cone(d_cur, rd, bang_max_rad * 1.15)
					p_pos[pb] = p_pos[pa] + d_cur * float(slens[k])
					acc_q = Quaternion(rd, d_cur)

		# 3. DistanceLink (Local Range + outward-only face supporting plane) & Torso/Arm Colliders.
		for i in count:
			if p_inv_mass[i] <= 0.0:
				continue
			var cur := p_pos[i]
			var n := p_norm[i]
			var sup := p_support[i]
			var lim := p_max_dist[i] * range_scale
			var z_i: int = p_zone[i]

			if z_i == Zone.FRONT_BANG:
				lim = minf(lim, 0.028)
			elif z_i == Zone.SIDE_HAIR:
				lim = minf(lim, 0.014 * side_scale)

			var is_long: bool = (z_i == Zone.PONYTAIL) or (z_i == Zone.TACHY_HAIR and p_row[i] >= 2)
			if is_long:
				# Cranium sphere push so free-swinging long strands wrap smoothly outside the head.
				var r_head := minf(_head_radius, p_rest[i].distance_to(_face_center_local) - 0.002)
				if r_head > 0.02:
					cur = _push_sphere(cur, _face_center_local, r_head)
				# Live animated torso capsule + L/R arm capsules + shoulder/hand spheres.
				if (z_i == Zone.PONYTAIL and p_row[i] >= 1) or p_row[i] >= 2:
					cur = _push_capsule(cur, _live_ta, _live_tb, 0.130)
					for sp in _live_arm_spheres:
						cur = _push_sphere(cur, sp.c, float(sp.r))
					for cap in _live_arm_capsules:
						cur = _push_capsule(cur, cap.a, cap.b, float(cap.r))

			# Hard outward supporting-plane clearance & Local Range clamp.
			var min_plane := sup + clearance
			var proj := cur.dot(n)
			if proj < min_plane:
				cur += n * (min_plane - proj)
			var offset := cur - p_rest[i]
			if not is_long:
				var nd := offset.dot(n)
				if nd < 0.0:
					offset -= n * nd
			offset = offset.limit_length(lim)
			cur = p_rest[i] + offset
			# Re-check hard clearance after clamping.
			proj = cur.dot(n)
			if proj < min_plane:
				cur += n * (min_plane - proj)

			# Constrained tangent-slide projection for ponytail vs animated arm capsules:
			# resolves crossed-arm overlaps without pulling particles outside Local Range (lim) or inside face plane.
			if z_i == Zone.PONYTAIL and p_row[i] >= 1:
				for _ai in 6:
					var pushed := false
					for cap in _live_arm_capsules:
						var cp := _closest_on_seg(cur, cap.a, cap.b)
						var d_cap := cur - cp
						var dl_cap := d_cap.length()
						var cr: float = float(cap.r)
						if dl_cap < cr:
							pushed = true
							var u := (d_cap / dl_cap) if dl_cap > 0.0001 else (cur - p_rest[i]).normalized()
							if u.is_zero_approx():
								u = Vector3.UP
							var out_pt := cp + u * (cr + 0.0005)
							var off_out := out_pt - p_rest[i]
							if off_out.length() > lim:
								var to_rest := p_rest[i] - out_pt
								var tang := to_rest - u * to_rest.dot(u)
								if tang.length() < 0.001:
									tang = u.cross(Vector3.UP if absf(u.y) < 0.9 else Vector3.RIGHT)
								if not tang.is_zero_approx():
									var slide := minf(tang.length(), (off_out.length() - lim) * 1.5 + 0.008)
									out_pt += tang.normalized() * slide
									var cp2 := _closest_on_seg(out_pt, cap.a, cap.b)
									var d2 := out_pt - cp2
									var l2 := d2.length()
									if l2 > 0.0001:
										out_pt = cp2 + (d2 / l2) * (cr + 0.0005)
							cur = out_pt
					if not pushed:
						break
					var off2 := cur - p_rest[i]
					if off2.length() > lim:
						cur = p_rest[i] + off2.limit_length(lim)
					proj = cur.dot(n)
					if proj < min_plane:
						cur += n * (min_plane - proj)
			p_pos[i] = cur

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
	for st in strands:
		var p_ids: Array = st.particles
		var bones: Array = st.bones
		var rloc: Array = st.rest_locals
		var rdirs: Array = st.rest_dirs
		var last_q := Quaternion.IDENTITY
		for k in bones.size():
			var p0 := p_pos[p_ids[k]]
			var p1 := p_pos[p_ids[k + 1]]
			var cur_dir := (p1 - p0).normalized()
			var rest_dir: Vector3 = rdirs[k]
			var rot_d := last_q
			if not cur_dir.is_zero_approx() and not rest_dir.is_zero_approx():
				rot_d = Quaternion(rest_dir, cur_dir)
				last_q = rot_d
			var tf := Transform3D(Basis(rot_d) * rloc[k].basis, p0)
			rig.set_bone_global_pose(bones[k], head_pose * tf)

func _draw_debug(head_world: Transform3D) -> void:
	var show := bool(params.debug_sim_mesh)
	debug_mesh.visible = show
	if not show:
		return
	_imm.clear_surfaces()
	_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	var col_struct := Color(0.30, 0.94, 1.0, 0.88)
	var col_lat := Color(1.0, 0.76, 0.36, 0.82)
	for lk in standard_links:
		var c := col_lat if lk.lateral else col_struct
		_imm.surface_set_color(c)
		_imm.surface_add_vertex(head_world * p_pos[lk.a])
		_imm.surface_set_color(c)
		_imm.surface_add_vertex(head_world * p_pos[lk.b])
	# Draw tiny cross markers at each simMesh particle (white=pin, orange=free).
	var r := 0.008
	for i in p_pos.size():
		var wp := head_world * p_pos[i]
		var mc := Color.WHITE if p_inv_mass[i] <= 0.0 else Color("ff9248")
		for ax in [Vector3.RIGHT * r, Vector3.UP * r, Vector3.BACK * r]:
			_imm.surface_set_color(mc)
			_imm.surface_add_vertex(wp - ax)
			_imm.surface_set_color(mc)
			_imm.surface_add_vertex(wp + ax)
	# Draw emerald wireframe capsules for torso and L/R arm colliders.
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

func min_ponytail_arm_clearance() -> float:
	var min_c := 99.0
	for i in p_pos.size():
		if p_zone[i] != Zone.PONYTAIL or p_row[i] < 1:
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
		var p_ids: Array = st.particles
		var rdirs: Array = st.rest_dirs
		var prev_q := Quaternion.IDENTITY
		for k in range(rdirs.size()):
			var d_cur := (p_pos[p_ids[k + 1]] - p_pos[p_ids[k]]).normalized()
			var ref_d: Vector3 = prev_q * (rdirs[k] as Vector3)
			var ang := rad_to_deg(acos(clampf(d_cur.dot(ref_d.normalized()), -1.0, 1.0)))
			mx = maxf(mx, ang)
			prev_q = Quaternion(rdirs[k], d_cur)
	return mx

func max_side_root_disp_mm() -> float:
	var mx := 0.0
	for i in p_pos.size():
		if p_zone[i] == Zone.SIDE_HAIR and p_row[i] <= 2:
			mx = maxf(mx, p_pos[i].distance_to(p_rest[i]) * 1000.0)
	return mx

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
	var range_scale := maxf(0.05, float(params.local_range_scale))
	for i in p_pos.size():
		var p := p_pos[i]
		if not p.is_finite():
			errs += 1
			continue
		if p_inv_mass[i] <= 0.0:
			continue
		var d := p - p_rest[i]
		if d.length() > p_max_dist[i] * range_scale + 0.0025:
			errs += 1
		if p.dot(p_norm[i]) - p_support[i] < clearance - 0.0001:
			errs += 1
	return errs
