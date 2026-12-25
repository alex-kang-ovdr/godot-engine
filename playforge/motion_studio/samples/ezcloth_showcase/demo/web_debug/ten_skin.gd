extends RefCounted

const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")

# Flat bind-space cloth bone solver for Ten / Toon characters.
# Body bones occupy 0..body_bone_count-1; planted cloth chains append starting
# at body_bone_count with flat binds (Transform3D.IDENTITY) so seam blending
# between body bones and cloth bones has exact zero rest error.
var total_bones := 0
var body_bone_count := 17
var names := PackedStringArray()
var rest := PackedVector3Array()
var parents := PackedInt32Array()
var anchor_bones := PackedInt32Array()
var per_part_counts: Array[int] = []
var _parts: Array[Dictionary] = []

func build(ten_model: RefCounted) -> bool:
	total_bones = 0
	body_bone_count = ten_model.bones.size()
	names.clear()
	rest.clear()
	parents.clear()
	anchor_bones.clear()
	per_part_counts.clear()
	_parts.clear()

	for pi in ten_model.parts.size():
		var part: Dictionary = ten_model.parts[pi]
		if not part.has("cloth_rig") or not (part.cloth_rig is Dictionary):
			per_part_counts.append(0)
			_parts.append({})
			continue
		var cr: Dictionary = part.cloth_rig
		var p_names: Array = cr.get("names", [])
		if p_names.is_empty():
			per_part_counts.append(0)
			_parts.append({})
			continue
		var base_idx: int = int(cr.get("base_index", body_bone_count + total_bones))
		var anchor_b: int = int(cr.get("anchor_bone", 1))
		var p_parents: Array = cr.get("parents", [])
		var p_rest_flat: Array = cr.get("rest", [])
		var p_chains: Array = cr.get("chains", [])
		var p_patches: Array = cr.get("patches", [])
		var sim_rest: PackedVector3Array = part.proxy.vertices if part.has("proxy") else part.vertices
		var n_local: int = p_names.size()
		if p_parents.size() != n_local or p_patches.size() != n_local or p_rest_flat.size() != n_local * 3:
			return false

		var chain_next := PackedInt32Array()
		var chain_prev := PackedInt32Array()
		chain_next.resize(n_local)
		chain_prev.resize(n_local)
		chain_next.fill(-1)
		chain_prev.fill(-1)
		for ch_v in p_chains:
			var ch: Array = ch_v
			for r in ch.size():
				var li := int(ch[r])
				if li < 0 or li >= n_local:
					return false
				if r + 1 < ch.size():
					chain_next[li] = int(ch[r + 1])
				if r > 0:
					chain_prev[li] = int(ch[r - 1])

		var bones_data: Array[Dictionary] = []
		var rest_positions := PackedVector3Array()
		rest_positions.resize(n_local)
		var patch_ids_arr: Array[PackedInt32Array] = []
		var patch_w_arr: Array[PackedFloat32Array] = []

		for k in n_local:
			var pd: Dictionary = p_patches[k]
			var ids := PackedInt32Array(pd.get("ids", []))
			var ws := PackedFloat32Array(pd.get("weights", []))
			if ids.is_empty() or ids.size() != ws.size():
				return false
			patch_ids_arr.append(ids)
			patch_w_arr.append(ws)
			rest_positions[k] = _patch_centroid(sim_rest, ids, ws)

		var part_global_offset := total_bones
		var rest_frames: Array[Transform3D] = []
		rest_frames.resize(n_local)

		for k in n_local:
			var pd: Dictionary = p_patches[k]
			var tris := PackedInt32Array(pd.get("tris", []))
			var oh_arr: Array = pd.get("outward", [0.0, 0.0, 1.0])
			var oh := Vector3(float(oh_arr[0]), float(oh_arr[1]), float(oh_arr[2]))
			if oh.length_squared() < 1e-6:
				oh = Vector3.BACK
			else:
				oh = oh.normalized()
			var z_raw := _patch_normal(sim_rest, tris)
			var normal_sign := 1.0
			if z_raw.length_squared() > 1e-10 and z_raw.dot(oh) < 0.0:
				normal_sign = -1.0
			var fallback_z := oh
			var r_frame := _compute_bone_frame(k, sim_rest, rest_positions, chain_next[k], chain_prev[k], tris, normal_sign, fallback_z)
			if not r_frame.is_finite():
				return false
			var r_inv := r_frame.affine_inverse()
			var chk := r_frame * r_inv
			if chk.origin.length() > 1e-3 or (chk.basis.x - Vector3.RIGHT).length() > 1e-3:
				return false
			rest_frames[k] = r_frame
			var lp := int(p_parents[k])
			var rest_rel_rot := Basis.IDENTITY
			if lp >= 0:
				rest_rel_rot = (rest_frames[lp].basis.transposed() * r_frame.basis).orthonormalized()

			bones_data.append({
				"ids": patch_ids_arr[k],
				"w": patch_w_arr[k],
				"tris": tris,
				"normal_sign": normal_sign,
				"fallback_z": r_frame.basis.z,
				"chain_next": chain_next[k],
				"chain_prev": chain_prev[k],
				"local_parent": lp,
				"global_index": base_idx + k,
				"rest_inv": r_inv,
				"rest_rel_rot": rest_rel_rot,
			})
			names.append(str(p_names[k]))
			rest.append(r_frame.origin)
			parents.append(-1 if lp < 0 else (part_global_offset + lp))
			anchor_bones.append(anchor_b)

		var rest_leg_min := PackedFloat32Array()
		if str(part.get("kind", "")) == "skirt":
			var rest_world := {}
			for bi in ten_model.bones.size():
				rest_world[ten_model.bones[bi]] = Transform3D(Basis.IDENTITY, ten_model.rest[bi])
			var p_set: Dictionary = part.settings if part.has("settings") else part.cloth.settings
			var rest_shapes := Binding.colliders(p_set, rest_world)
			rest_leg_min.resize(n_local)
			for k in n_local:
				var sd_min := INF
				for si in range(1, rest_shapes.size()):
					var sh: Array = rest_shapes[si]
					var res_sd := _cap_sd_normal(rest_positions[k], sh[0], sh[1], float(sh[2]), float(sh[3]), ten_model.rest[anchor_b])
					sd_min = minf(sd_min, float(res_sd[0]))
				rest_leg_min[k] = sd_min

		total_bones += n_local
		per_part_counts.append(n_local)
		_parts.append({
			"anchor_bone": anchor_b,
			"bones": bones_data,
			"rest_leg_min": rest_leg_min,
			"rest_positions": rest_positions,
		})
	return total_bones > 0

func solve_palette(
	body_skin: Array[Transform3D],
	part_sim_pts: Array,
	part_enabled: Array[bool],
	limit_angles: Array[float],
	part_leg_shapes: Array = [],
	bone_margin: float = 0.014,
	ground_y_local: float = -999.0,
) -> Array[Transform3D]:
	var palette: Array[Transform3D] = body_skin.duplicate()
	palette.resize(body_bone_count + total_bones)
	for i in range(body_bone_count, palette.size()):
		palette[i] = Transform3D.IDENTITY

	for pi in _parts.size():
		var pd: Dictionary = _parts[pi]
		if pd.is_empty():
			continue
		var bones_data: Array = pd.bones
		var anchor_b: int = int(pd.anchor_bone)
		var enabled: bool = pi < part_enabled.size() and bool(part_enabled[pi])
		var sim_pts: PackedVector3Array = part_sim_pts[pi] if pi < part_sim_pts.size() else PackedVector3Array()
		if not enabled or sim_pts.is_empty():
			var anchor_xf: Transform3D = body_skin[anchor_b] if anchor_b < body_skin.size() else Transform3D.IDENTITY
			for b_i in bones_data.size():
				var bd: Dictionary = bones_data[b_i]
				palette[int(bd.global_index)] = anchor_xf
			continue

		var n_local := bones_data.size()
		var positions := PackedVector3Array()
		positions.resize(n_local)
		for k in n_local:
			var bd: Dictionary = bones_data[k]
			positions[k] = _patch_centroid(sim_pts, bd.ids, bd.w)

		if pi < part_leg_shapes.size() and part_leg_shapes[pi] is Array and not (part_leg_shapes[pi] as Array).is_empty() and pd.has("rest_leg_min"):
			var leg_shapes: Array = part_leg_shapes[pi]
			var rmins: PackedFloat32Array = pd.rest_leg_min
			var rpos: PackedVector3Array = pd.rest_positions
			var pelvis_pos: Vector3 = body_skin[anchor_b].origin if anchor_b < body_skin.size() else Vector3.ZERO
			if rmins.size() == n_local and rpos.size() == n_local:
				for _pass_i in 2:
					for k in n_local:
						var rmin := rmins[k]
						var req := minf(bone_margin, maxf(0.008, rmin)) if (absf(rpos[k].x) > 0.025 and rmin > -0.005) else minf(bone_margin, rmin)
						var pk := positions[k]
						for sh in leg_shapes:
							var sh_a: Array = sh
							if float(sh_a[2]) > 2.0 or float(sh_a[3]) > 2.0:
								continue
							var res := _cap_sd_normal(pk, sh_a[0], sh_a[1], float(sh_a[2]), float(sh_a[3]), pelvis_pos)
							var sd := float(res[0])
							if sd < req:
								pk += (res[1] as Vector3) * (req - sd)
						positions[k] = pk

		if ground_y_local > -900.0:
			var g_min := ground_y_local + 0.005
			for k in n_local:
				if positions[k].y < g_min:
					positions[k].y = g_min

		var max_ang_deg: float = float(limit_angles[pi]) if pi < limit_angles.size() else 180.0
		var clamp_ang := max_ang_deg < 179.9
		var max_rad := deg_to_rad(clampf(max_ang_deg, 1.0, 180.0))
		var cur_bases: Array[Basis] = []
		cur_bases.resize(n_local)

		for k in n_local:
			var bd: Dictionary = bones_data[k]
			var frame := _compute_bone_frame(
				k,
				sim_pts,
				positions,
				int(bd.chain_next),
				int(bd.chain_prev),
				bd.tris,
				float(bd.normal_sign),
				bd.fallback_z,
			)
			var cur_b := frame.basis
			var lp := int(bd.local_parent)
			if clamp_ang and lp >= 0:
				var exp_b: Basis = cur_bases[lp] * (bd.rest_rel_rot as Basis)
				var dq: Quaternion = (exp_b.transposed() * cur_b).orthonormalized().get_rotation_quaternion()
				if dq.w < 0.0:
					dq = -dq
				var ang := dq.get_angle()
				if ang > max_rad and ang > 0.0001:
					var axis := dq.get_axis()
					if axis.is_finite() and axis.length_squared() > 0.5:
						cur_b = (exp_b * Basis(Quaternion(axis.normalized(), max_rad))).orthonormalized()
			cur_bases[k] = cur_b
			var out_xf := Transform3D(cur_b, frame.origin) * (bd.rest_inv as Transform3D)
			palette[int(bd.global_index)] = out_xf if out_xf.is_finite() else Transform3D.IDENTITY

	return palette

static func _cap_sd_normal(p: Vector3, a: Vector3, b: Vector3, ra: float, rb: float, fallback_center: Vector3) -> Array:
	var ab := b - a
	var l2 := ab.length_squared()
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 1e-8 else 0.0
	var c := a + ab * t
	var r := lerpf(ra, rb, t)
	var d := p - c
	var dist := d.length()
	var n: Vector3
	if dist > 1e-4:
		n = d / dist
	else:
		var h := p - fallback_center
		h.y = 0.0
		n = h.normalized() if h.length_squared() > 1e-6 else Vector3.BACK
	return [dist - r, n]

static func _patch_centroid(pts: PackedVector3Array, ids: PackedInt32Array, ws: PackedFloat32Array) -> Vector3:
	var acc := Vector3.ZERO
	var cnt := pts.size()
	for i in ids.size():
		var vi := ids[i]
		if vi >= 0 and vi < cnt:
			acc += pts[vi] * ws[i]
	return acc

static func _patch_normal(pts: PackedVector3Array, tris: PackedInt32Array) -> Vector3:
	var n := Vector3.ZERO
	var cnt := pts.size()
	for k in range(0, tris.size() - 2, 3):
		var ia := tris[k]
		var ib := tris[k + 1]
		var ic := tris[k + 2]
		if ia < 0 or ib < 0 or ic < 0 or ia >= cnt or ib >= cnt or ic >= cnt:
			continue
		n += (pts[ib] - pts[ia]).cross(pts[ic] - pts[ia])
	return n

static func _compute_bone_frame(
	idx: int,
	pts: PackedVector3Array,
	positions: PackedVector3Array,
	chain_next: int,
	chain_prev: int,
	tris: PackedInt32Array,
	normal_sign: float,
	fallback_z: Vector3,
) -> Transform3D:
	var p := positions[idx]
	var y_axis := Vector3.DOWN
	if chain_next >= 0:
		var dn := positions[chain_next] - p
		if dn.length_squared() > 1e-8:
			y_axis = dn.normalized()
	elif chain_prev >= 0:
		var dn := p - positions[chain_prev]
		if dn.length_squared() > 1e-8:
			y_axis = dn.normalized()

	var z_raw := _patch_normal(pts, tris) * normal_sign
	if z_raw.length_squared() < 1e-10:
		z_raw = fallback_z
	var x_axis := y_axis.cross(z_raw)
	if x_axis.length_squared() < 1e-8:
		var ref := Vector3.RIGHT if absf(y_axis.x) < 0.9 else Vector3.BACK
		x_axis = y_axis.cross(ref)
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(y_axis).normalized()
	return Transform3D(Basis(x_axis, y_axis, z_axis), p)
