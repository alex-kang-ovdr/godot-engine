extends RefCounted

# EzCloth (btCloth::Spring architecture) uniform 2-column quad-card simMesh -> Skeleton3D bone solver.
# Every simulated hair chain (Eve front bangs, ponytail, and Tachy hair) is built as a uniform
# 2-column rectangular quad strip (cols >= 2) with rung-width + diagonal shear links, parallel-
# transported rest frames, and 3-axis orthonormal swing+twist bone reconstruction.
# Front bangs (Zone.FRONT_BANG) use grain-aligned vertex alpha stiffness (COLOR_0.a) and
# skyward billowing lift.

enum Zone { FRONT_BANG = 0, PONYTAIL = 1, TACHY_HAIR = 2 }

const EVE_FRONT_BANG_PREFIXES := [
	"EzHair_Bang_R1_",
	"EzHair_Bang_CR_",
	"EzHair_Bang_CL_",
	"EzHair_Bang_L1_",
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
		"bang_alpha_stiff": 0.78,
		"bang_bend_stiffness": 0.58,
		"bang_max_bend_deg": 28.0,
		"bang_lift": 1.00,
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
	"bang_alpha_stiff": 0.78,
	"bang_bend_stiffness": 0.58,
	"bang_max_bend_deg": 32.0,
	"bang_lift": 1.15,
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

## World-space gravity direction and strength multiplier (magnitude is clamped to 0..2).
var gravity_vector := Vector3.DOWN

var rig: Skeleton3D
var head_bone := -1
var _head_rest := Transform3D.IDENTITY
var _head_rest_inv := Transform3D.IDENTITY
var _face_center_local := Vector3.ZERO
var face_shape: Dictionary
var face_pose: Transform3D
# Head-local distance graph (metres). Only row zero is pinned.
# At the default 1.25 scale the next rows travel 15, 80 and 250 mm.
const TAIL_ROOT_RANGE := [0.0, 0.012, 0.064, 0.200]
var _tail_tie_bone := -1
var _tail_tie_rest := Transform3D.IDENTITY
var _tail_strand_ids: Array[int] = []
var _bang_strand_ids: Array[int] = []
var _tachy_strand_ids: Array[int] = []
var _chain_groups: Array[Dictionary] = []     # {strands: Array[int], pairs: Array[Dictionary]}

# Flat btCloth particle buffers (in Head-local space).
var ten: RefCounted
var p_pos := PackedVector3Array()
var p_rest := PackedVector3Array()
var p_norm := PackedVector3Array()
var p_support := PackedFloat32Array()
var p_inv_mass := PackedFloat32Array()
var p_max_dist := PackedFloat32Array()
var p_sheet := PackedInt32Array()
var p_row := PackedInt32Array()
var strand_wetness := PackedFloat32Array()
var p_strand_id := PackedInt32Array()
var p_zone := PackedInt32Array()
var p_vtx_stiff := PackedFloat32Array()
var _vtx_alpha_sampled := false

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
## 1 simulated ribbon mesh, 2 driven skeleton bones, 3 active colliders, 4 all.
var view_mode := 4

var previous := Transform3D.IDENTITY
var last_speed := Vector3.ZERO
var _last_grav_local := Vector3.ZERO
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

func _clear_data() -> void:
	p_pos.clear()
	p_rest.clear()
	p_norm.clear()
	p_support.clear()
	p_inv_mass.clear()
	p_max_dist.clear()
	p_sheet.clear()
	p_row.clear()
	p_strand_id.clear()
	p_zone.clear()
	p_vtx_stiff.clear()
	_vtx_alpha_sampled = false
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

func _compute_face_planes(face: MeshInstance3D) -> PackedVector3Array:
	var raw: PackedVector3Array = face.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var skin := PackedVector3Array()
	skin.resize(raw.size())
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	var lower := raw[0]
	var upper := raw[0]
	for i in raw.size():
		lower = lower.min(raw[i])
		upper = upper.max(raw[i])
		var lv := _head_rest_inv * raw[i]
		skin[i] = lv
		lo = lo.min(lv)
		hi = hi.max(lv)
	_face_center_local = (lo + hi) * 0.5 + Vector3(0.0, 0.020, 0.0)
	# Fit in model space (+Z forward) before rotating into the Head solver frame.
	# The face mesh includes the neck, so only the forward band defines the chin.
	var width := upper.x - lower.x
	var mid := (upper.x + lower.x) * 0.5
	var chin_y := upper.y
	for v in raw:
		if v.z > upper.z - width * 0.27 and absf(v.x-mid) < width * 0.18:
			chin_y = minf(chin_y,v.y)
	var small := clampf(width * 0.29,0.042,0.050)
	var large := clampf(width * 0.51,0.074,0.084)
	var chin := _head_rest_inv * Vector3(mid,chin_y+small,upper.z-small)
	var skull := _head_rest_inv * Vector3(mid,upper.y-large,lower.z+large)
	face_pose = Transform3D(Basis(Quaternion(Vector3.UP,chin.direction_to(skull))),chin.lerp(skull,0.5))
	face_shape = {"type":"taperedCapsule","height":chin.distance_to(skull),"radius":small,
		"endRadius":large,"pinchEnabled":false}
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
	if zone == Zone.FRONT_BANG:
		im = 0.0 if row == 0 else lerpf(0.22, 1.05, t)
	elif zone == Zone.PONYTAIL:
		im = 0.0 if row == 0 else (0.14 if row == 1 else lerpf(0.50, 1.15, t))
		max_d = TAIL_ROOT_RANGE[row] if row < TAIL_ROOT_RANGE.size() else max_tip_range
	if zone == Zone.TACHY_HAIR and row == 1:
		max_d = minf(max_d,0.010)
	var idx := p_pos.size()
	p_pos.append(p)
	p_rest.append(p)
	p_norm.append(n)
	p_support.append(sup)
	p_inv_mass.append(im)
	p_max_dist.append(max_d)
	p_sheet.append(sheet)
	p_row.append(row)
	p_strand_id.append(strand_id)
	p_zone.append(zone)
	p_vtx_stiff.append(1.0 if row == 0 else pow(1.0 - t, 1.35))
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
		elif zone == Zone.PONYTAIL and _tail_tie_bone >= 0:
			gp = _tail_tie_rest.origin + (gp - _tail_tie_rest.origin).limit_length(0.006)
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
		var width := 0.006 if zone == Zone.PONYTAIL and r == 0 else hw
		var pl := centers[r] - sides[r] * width
		var pr := centers[r] + sides[r] * width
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
		if set_bang_mass:
			p_inv_mass[pid] = 0.0 if r == 0 else lerpf(1.05, 0.20, s_val)

func setup_eve(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D, bangs_mesh: MeshInstance3D = null, numbered_tail := false) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	source_label = "eve"
	var skin := _compute_face_planes(face)

	# Sheet 0: 4 Front Bang 2-column uniform quad cards (5 rows x 2 cols each = 40p, 16q, 12b).
	var front_bang_strands: Array[int] = []
	for prefix in EVE_FRONT_BANG_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			front_bang_strands.append(_add_2col_card_strand(prefix, 0, bones, skin, 0.14, Zone.FRONT_BANG, 5, 0.022))
	_bang_strand_ids = front_bang_strands.duplicate()
	if front_bang_strands.size() >= 2:
		_register_anti_clump_group(front_bang_strands, 1, 0.68, 0.014, 0.026)

	# Sample baked root-to-tip vertex alpha stiffness (COLOR_0.a) onto Front Bangs.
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
	# Cache rigid hair-tie anchor bone (Ab-TL-HairB01) and lock it out of simulation chains.
	_tail_tie_bone = rig.find_bone("Ab-TL-HairB01")
	if _tail_tie_bone >= 0:
		_tail_tie_rest = _head_rest_inv * rig.get_bone_global_rest(_tail_tie_bone)

	# The cutting demo's skin uses nine numbered outer chains around HairB.
	var prefixes := EVE_TAIL_PREFIXES.duplicate()
	if numbered_tail:
		for index in range(1,10): prefixes.append("EzTail_%02d_" % index)
	var tail_strands: Array[int] = []
	for tprefix in prefixes:
		var tbones := _find_chain_bones(tprefix)
		if tprefix == "Ab-TL-HairB" and _tail_tie_bone >= 0:
			tbones.erase(_tail_tie_bone)
		if tbones.size() >= 2:
			tail_strands.append(_add_2col_card_strand(tprefix, 2, tbones, skin, 0.38, Zone.PONYTAIL, 10, 0.028))
	_tail_strand_ids = tail_strands.duplicate()
	if tail_strands.size() >= 2:
		_register_anti_clump_group(tail_strands, 2, 0.72, 0.024, 0.042)

	var qs := quad_quality_stats()
	var bva_str := "%.2f->%.2f" % [root_sum / maxf(1.0, float(fb_cnt)), tip_sum / maxf(1.0, float(fb_cnt))]
	print("EZCLOTH eve particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " strands=", strands.size(), " tail_chains=", tail_strands.size(), " quads=", qs.quad_count, " min_cols=", qs.min_cols, " dy_err=", snappedf(float(qs.max_dy_err), 0.001), " corner_deg=", snappedf(float(qs.avg_corner_deg), 0.1), " inter_links=", inter_chain_link_count(), " bang_vtx_alpha=", bva_str, " sampled=", _vtx_alpha_sampled)

func setup_tachy(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_clear_data()
	source_label = "tachy"
	var skin := _compute_face_planes(face)

	var tach_strands: Array[int] = []
	for prefix in TACHY_HAIR_PREFIXES:
		var bones := _find_chain_bones(prefix)
		if bones.size() >= 2:
			var rows := 6 if rig.get_bone_name(bones[0]).ends_with("00") else 5
			tach_strands.append(_add_2col_card_strand(prefix, 0, bones, skin, 0.22, Zone.TACHY_HAIR, rows, 0.028))
	_tachy_strand_ids = tach_strands.duplicate()
	if tach_strands.size() >= 2:
		_register_anti_clump_group(tach_strands, 1, 0.68, 0.018, 0.036)
	var qs := quad_quality_stats()
	print("EZCLOTH tachy particles=", p_pos.size(), " links=", standard_links.size() + bend_links.size() + stretch_links.size(), " bones=", _total_bones, " strands=", strands.size(), " quads=", qs.quad_count, " min_cols=", qs.min_cols, " dy_err=", snappedf(float(qs.max_dy_err), 0.001), " corner_deg=", snappedf(float(qs.avg_corner_deg), 0.1), " inter_links=", inter_chain_link_count())

func _register_anti_clump_group(s_ids: Array[int], start_row: int, ratio: float, min_d: float, max_d: float) -> void:
	var pairs: Array[Dictionary] = []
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
				var dir := (diff / rest_d) if rest_d > 0.0005 else Vector3(1.0 if (j % 2 == 0) else -1.0, 0.0, 0.15).normalized()
				pairs.append({"la": la_i, "ra": ra_i, "lb": lb_i, "rb": rb_i, "sep": sep, "dir": dir})
	if not pairs.is_empty():
		_chain_groups.append({"strands": s_ids.duplicate(), "pairs": pairs})

func apply_preset(preset_name: String) -> void:
	if not PRESETS.has(preset_name):
		return
	var p: Dictionary = PRESETS[preset_name]
	for k in p:
		params[k] = p[k]
	_active_preset = preset_name

func set_solver(next: RefCounted) -> bool:
	if not next or not next.configure(self): return false
	ten = next
	return true

func reset_state() -> void:
	fresh = true
	_min_gap_seen = INF
	_peak_seen = 0.0
	for i in p_pos.size():
		p_pos[i] = p_rest[i]

func tick(head_world: Transform3D, dt: float) -> void:
	if not rig or head_bone < 0 or p_pos.is_empty():
		return
	if dt <= 0.0:
		return
	var _t0 := Time.get_ticks_usec()
	_clock += dt
	var grav_world := gravity_vector.limit_length(2.0) * 9.81
	var grav_local := head_world.basis.inverse() * grav_world

	if not bool(params.enabled):
		for i in p_pos.size():
			p_pos[i] = p_rest[i]
		last_wind_vec = Vector3.ZERO
		_apply_to_skeleton()
		_draw_debug(head_world)
		last_solve_us = Time.get_ticks_usec() - _t0
		return

	if fresh or head_world.origin.distance_to(previous.origin) > 0.45:
		if ten and ten.ticks > 0: ten.quad_count = -1
		previous = head_world
		last_speed = Vector3.ZERO
		_last_grav_local = grav_local
		fresh = false
		for i in p_pos.size():
			p_pos[i] = p_rest[i]

	var count := p_pos.size()
	var speed := (head_world.origin - previous.origin) / dt
	var accel_local := head_world.basis.inverse() * ((last_speed - speed) / dt).limit_length(42.0)
	var grav_delta := (grav_local - _last_grav_local) * float(params.gravity_scale)
	last_speed = speed
	previous = head_world

	var az: float = deg_to_rad(float(params.get("wind_azimuth_deg", 20.0)))
	var el: float = deg_to_rad(float(params.get("wind_elevation_deg", 10.0)))
	var wdir := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el)).normalized()
	params["wind_dir"] = wdir
	var w_str := float(params.wind_strength)
	var gust_amp: float = float(params.get("wind_gust", 0.45))
	var wfreq: float = maxf(0.2, float(params.get("wind_freq", 4.2)))
	var wave: float = maxf(0.0, 0.72 + gust_amp * (0.72 * sin(_clock * wfreq) + 0.28 * cos(_clock * wfreq * 2.21)))
	last_wind_vec = wdir * w_str * wave * 9.2

	var range_scale := maxf(0.05, float(params.local_range_scale))
	var clearance := maxf(0.001, float(params.face_clearance_mm) * 0.001)
	var grav_scale := float(params.gravity_scale)
	var bang_alpha_s := clampf(float(params.get("bang_alpha_stiff", 0.78)), 0.0, 1.0)
	var bang_max_rad := deg_to_rad(clampf(float(params.get("bang_max_bend_deg", 32.0)), 1.0, 60.0))

	var base_force := accel_local * 1.35 + grav_delta * 0.75 + grav_local * ((grav_scale - 1.0) * 0.45)

	# Other viewers can instantiate the same hair without a cutting lab.
	if not ten and not set_solver(preload("res://scripts/hair_ten.gd").new()):
		push_error("EzCloth hair setup failed")
		return
	if not ten.advance(self,dt,base_force,grav_local,head_world.basis.inverse()*last_wind_vec,accel_local * 1.35):
		push_error("Native hair solver failed")
		return

	# Commit the shared ribbon contacts and style before mapping the solver pose.
	var style := Vector2(bang_max_rad, bang_alpha_s)
	if not ten.finish_projection(self, Vector2(range_scale, clearance), style):
		push_error("EzCloth hair projection failed")
		return

	for i in count:
		if p_inv_mass[i] <= 0.0:
			continue
		if p_zone[i] != Zone.PONYTAIL or p_row[i] < TAIL_ROOT_RANGE.size():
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
	for st in strands:
		var l_ids: Array = st.left_ids
		var r_ids: Array = st.right_ids
		var bones: Array = st.bones
		var bone_u: Array = st.bone_u
		var rloc: Array = st.rest_locals
		var rframes: Array = st.rest_frames
		var roffs: Array = st.bone_rest_offsets
		for k in bones.size():
			var u0: float = bone_u[k]
			var u1: float = bone_u[k + 1]
			var l0 := _sample_rail(l_ids, u0)
			var r0 := _sample_rail(r_ids, u0)
			var l1 := _sample_rail(l_ids, u1)
			var r1 := _sample_rail(r_ids, u1)
			var c0 := 0.5 * (l0 + r0)
			var c1 := 0.5 * (l1 + r1)
			var rf: Basis = rframes[k]
			var cur_basis := _make_ribbon_basis(r0 - l0, c1 - c0, rf.z)
			var rot_b := cur_basis * rf.transposed()
			var tf := Transform3D(rot_b * (rloc[k] as Transform3D).basis, c0 + rot_b * (roffs[k] as Vector3))
			# The simulation starts at the tie, but each skinned root has its own
			# bind offset. Rotating that offset makes the joint orbit the tie.
			if k == 0 and st.zone == Zone.PONYTAIL:
				tf.origin = rloc[k].origin
			rig.set_bone_global_pose(int(bones[k]), head_pose * tf)

func _zone_border_color(z: int, strand_id: int = -1) -> Color:
	if z == Zone.FRONT_BANG:
		return Color(1.0, 0.54, 0.68, 0.94)
	if z == Zone.PONYTAIL and strand_id >= 0:
		var slot := _tail_strand_ids.find(strand_id)
		var pal := [Color("38e8ff"), Color("5caeff"), Color("ffbe4f"), Color("d478ff")]
		if slot >= 0 and slot < pal.size():
			var pc: Color = pal[slot]
			pc.a = 0.95
			return pc
	return Color(0.28, 0.95, 1.0, 0.92)

func _draw_debug(head_world: Transform3D) -> void:
	var show := bool(params.debug_sim_mesh) and view_mode != 3
	debug_mesh.visible = show
	if not show:
		return
	_imm.clear_surfaces()
	var show_mesh := view_mode == 1 or view_mode == 4
	var show_bones := view_mode == 2 or view_mode == 4
	if not ((show_mesh and not sim_quads.is_empty()) or (show_bones and not strands.is_empty())):
		return

	# Actual deformed simMesh: a readable through-model card wireframe.
	_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	if show_mesh:
		for q in sim_quads:
			var ids: Array[int] = [int(q.a), int(q.b), int(q.c), int(q.d)]
			var c := _zone_border_color(int(q.zone), p_strand_id[int(q.a)])
			for edge in 4:
				var a := ids[edge]
				var b := ids[(edge + 1) % 4]
				_imm.surface_set_color(c)
				_imm.surface_add_vertex(head_world * p_pos[a])
				_imm.surface_set_color(c)
				_imm.surface_add_vertex(head_world * p_pos[b])
		# Subtle diagonals expose the actual quad topology through the card.
		for lk in standard_links:
			if int(lk.kind) != 2:
				continue
			var a: int = lk.a
			var b: int = lk.b
			_imm.surface_set_color(Color(1.0, 0.78, 0.35, 0.42))
			_imm.surface_add_vertex(head_world * p_pos[a])
			_imm.surface_set_color(Color(1.0, 0.78, 0.35, 0.42))
			_imm.surface_add_vertex(head_world * p_pos[b])
	if show_bones:
		# Draw the posed skeleton segments used by each strand, plus small
		# cross-sections aligned to bone axes to make depth/orientation legible.
		var drawn_bones := {}
		for st in strands:
			for bone_value in st.bones:
				var bone := int(bone_value)
				if drawn_bones.has(bone) or bone < 0:
					continue
				drawn_bones[bone] = true
				var pose := rig.get_bone_global_pose(bone)
				var child_w := rig.global_transform * pose.origin
				var parent_id := rig.get_bone_parent(bone)
				if parent_id >= 0:
					var parent_w := rig.global_transform * rig.get_bone_global_pose(parent_id).origin
					var c := _zone_border_color(int(st.zone), -1)
					_imm.surface_set_color(Color.WHITE)
					_imm.surface_add_vertex(parent_w)
					_imm.surface_set_color(Color.WHITE)
					_imm.surface_add_vertex(child_w)
					var side := pose.basis.x.normalized() * 0.003
					var depth := pose.basis.z.normalized() * 0.003
					for off in [side, -side, depth, -depth]:
						_imm.surface_set_color(c)
						_imm.surface_add_vertex(child_w + off)
						_imm.surface_set_color(c)
						_imm.surface_add_vertex(child_w - off)

	_imm.surface_end()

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
		for sid in _tail_strand_ids:
			var strand := strands[sid]
			var root := head_inv * rig.get_bone_global_pose(strand.bones[0])
			mx = maxf(mx, root.origin.distance_to(strand.rest_locals[0].origin) * 1000.0)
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
	var range_scale := maxf(0.05, float(params.local_range_scale))
	for i in p_pos.size():
		var p := p_pos[i]
		if not p.is_finite():
			errs += 1
			continue
		if p_inv_mass[i] <= 0.0:
			continue
		if p_zone[i] == Zone.PONYTAIL and p_row[i] >= TAIL_ROOT_RANGE.size():
			continue # No bind-pose range or plane on the free length.
		var d := p - p_rest[i]
		if d.length() > p_max_dist[i] * range_scale + 0.0025:
			errs += 1
		if p.dot(p_norm[i]) - p_support[i] < clearance - 0.0001:
			errs += 1
	return errs
