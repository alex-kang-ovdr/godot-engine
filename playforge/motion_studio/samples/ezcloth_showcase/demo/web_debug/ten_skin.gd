extends RefCounted

const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")

# Flat bind-space cloth bone solver for Ten / Toon characters.
# Body bones occupy 0..body_bone_count-1; planted cloth chains append starting
# at body_bone_count with flat binds (Transform3D.IDENTITY) so seam blending
# between body bones and cloth bones has exact zero rest error.
var total_bones := 0
var generated := false
var _particle_map: RefCounted
var _particle_ids := PackedInt32Array()
var _particle_sections := PackedInt32Array()
var _particle_joints: Array[PackedInt32Array] = []
var _particle_weights: Array[PackedFloat32Array] = []
var _particle_widths: Array[int] = []
var _particle_counts: Array[int] = []
var body_bone_count := 17
var names := PackedStringArray()
var rest := PackedVector3Array()
var parents := PackedInt32Array()
var anchor_bones := PackedInt32Array()
var per_part_counts: Array[int] = []
var _parts: Array[Dictionary] = []

func build(ten_model: RefCounted, generated_mapping: bool = false) -> bool:
	total_bones = 0
	generated = generated_mapping
	_particle_map = null
	body_bone_count = ten_model.bones.size()
	names.clear()
	rest.clear()
	parents.clear()
	anchor_bones.clear()
	per_part_counts.clear()
	_parts.clear()
	_particle_ids.clear()
	_particle_sections.clear()
	_particle_joints.clear()
	_particle_weights.clear()
	_particle_widths.clear()
	_particle_counts.clear()
	if generated:
		return _build_generated(ten_model)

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
		var cluster: RefCounted = ClassDB.instantiate("EzClothBoneMap")
		if cluster == null:
			return false
		if base_idx != body_bone_count + total_bones or anchor_b < 0 or anchor_b >= body_bone_count:
			return false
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
			var z_raw: Vector3 = cluster.patch_normal(sim_rest, tris)
			var normal_sign := -1.0 if z_raw.length_squared() > 1e-10 and z_raw.dot(oh) < 0.0 else 1.0
			var lp: int = int(p_parents[k])
			if lp >= k:
				return false
			var r_frame: Transform3D = cluster.cluster_frame(k, sim_rest, rest_positions, chain_next[k], chain_prev[k], tris, normal_sign, oh)
			if not r_frame.is_finite():
				return false
			var r_inv := r_frame.affine_inverse()
			var chk := r_frame * r_inv
			if chk.origin.length() > 1e-3 or (chk.basis.x - Vector3.RIGHT).length() > 1e-3:
				return false
			rest_frames[k] = r_frame
			var rest_rel_rot := Basis.IDENTITY
			if lp >= 0:
				rest_rel_rot = (rest_frames[lp].basis.transposed() * r_frame.basis).orthonormalized()
			bones_data.append({"ids": patch_ids_arr[k], "w": patch_w_arr[k], "tris": tris, "normal_sign": normal_sign, "fallback_z": r_frame.basis.z, "chain_next": chain_next[k], "chain_prev": chain_prev[k], "local_parent": lp, "global_index": base_idx + k, "rest_inv": r_inv, "rest_rel_rot": rest_rel_rot})
			names.append(str(p_names[k]))
			rest.append(r_frame.origin)
			parents.append(-1 if lp < 0 else (part_global_offset + lp))
			anchor_bones.append(anchor_b)
		if not cluster.configure_clusters(bones_data):
			return false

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
			"base": base_idx,
			"cluster_map": cluster,
			"rest_leg_min": rest_leg_min,
			"rest_positions": rest_positions,
		})
	return total_bones > 0


func _build_generated(actor: RefCounted) -> bool:
	for i in actor.parts.size():
		var part: Dictionary = actor.parts[i]
		if part.has("motion") or part.has("ribbons") or not part.has("cloth"):
			return false
		var start := names.size()
		if not _bind_generated_part(part, i):
			return false
		per_part_counts.append(names.size() - start)
		_particle_counts.append(part.vertices.size())
	total_bones = names.size()
	_particle_map = ClassDB.instantiate("EzClothBoneMap")
	if _particle_map == null or not _particle_map.configure_particles(_particle_sections, anchor_bones, _particle_ids):
		return false
	return total_bones > 0

func _bind_generated_part(part: Dictionary, section: int) -> bool:
	var proxy: Dictionary = part.get("proxy", {})
	var verts: PackedVector3Array = proxy.get("vertices", part.vertices)
	var travel: PackedFloat32Array = proxy.get("travel", part.cloth.settings.travelCm)
	var count: int = part.vertices.size()
	if count == 0 or travel.size() != count or part.weights.size() != count * 4 or part.joints.size() != count * 4:
		return false
	@warning_ignore("integer_division")
	var stride: int = proxy.ids.size() / count if not proxy.is_empty() else 1
	if stride < 1 or stride > 5:
		return false
	var lookup := {}
	var joints := PackedInt32Array()
	var weights := PackedFloat32Array()
	var width := 4
	for v in count:
		var begin := joints.size()
		var j := 0
		var k := 0
		var jw := 0.0
		var pw := 0.0
		var fixed := travel[v] <= 0.0
		while j < 4 and k < stride:
			if jw <= 0.0:
				jw = part.weights[4 * v + j]
				if jw <= 0.0:
					j += 1
					continue
			if pw <= 0.0:
				pw = 1.0 if fixed or proxy.is_empty() else float(proxy.influence[v * stride + k])
				if pw <= 0.0:
					k += 1
					continue
			var joint: int = part.joints[4 * v + j]
			if joint < 0 or joint >= body_bone_count:
				return false
			var index := joint
			if not fixed:
				var pid: int = v if proxy.is_empty() else int(proxy.ids[v * stride + k])
				if pid < 0 or pid >= verts.size():
					return false
				var key := Vector2i(joint, pid)
				if not lookup.has(key):
					lookup[key] = body_bone_count + names.size()
					names.append("cloth_%d_%d_%d" % [section, joint, pid])
					parents.append(-1)
					rest.append(verts[pid])
					anchor_bones.append(joint)
					_particle_ids.append(pid)
					_particle_sections.append(section)
				index = lookup[key]
			var w := minf(jw, pw)
			joints.append(index)
			weights.append(w)
			jw -= w
			pw -= w
			if jw <= 0.0:
				j += 1
			if pw <= 0.0:
				k += 1
				if fixed:
					break
		var total := 0.0
		for n in range(begin, weights.size()):
			total += weights[n]
		if absf(total - 1.0) > 0.001 or joints.size() > begin + 8:
			return false
		if joints.size() > begin + 4:
			width = 8
		joints.resize(begin + 8)
		weights.resize(begin + 8)
	_particle_joints.append(joints)
	_particle_weights.append(weights)
	_particle_widths.append(width)
	return true

func render_weights(section: int, render_map: PackedInt32Array, count: int) -> Dictionary:
	if section < 0 or section >= _particle_joints.size():
		return {}
	var src_joints: PackedInt32Array = _particle_joints[section]
	var src_weights: PackedFloat32Array = _particle_weights[section]
	var width: int = _particle_widths[section]
	var src_count: int = _particle_counts[section]
	var joints := PackedInt32Array()
	var weights := PackedFloat32Array()
	for v in count:
		var i := v if render_map.is_empty() else render_map[v]
		if i < 0 or i >= src_count:
			return {}
		for k in width:
			joints.append(src_joints[i * 8 + k])
			weights.append(src_weights[i * 8 + k])
	return {"joints": joints, "weights": weights}

func solve_palette(
	body_skin: Array[Transform3D],
	part_sim_pts: Array,
	part_enabled: Array[bool],
	limit_angles: Array[float],
	part_leg_shapes: Array = [],
	bone_margin: float = 0.014,
	ground_y_local: float = -999.0,
	particle_targets: Array = [],
) -> Array[Transform3D]:
	if generated:
		return _particle_map.particle_palette(body_skin, part_sim_pts, particle_targets, part_enabled)
	var palette: Array[Transform3D] = body_skin.duplicate()
	palette.resize(body_bone_count + total_bones)
	for i in range(body_bone_count, palette.size()):
		palette[i] = Transform3D.IDENTITY

	for pi in _parts.size():
		var pd: Dictionary = _parts[pi]
		if pd.is_empty():
			continue
		var n_local: int = per_part_counts[pi]
		var anchor_b: int = int(pd.anchor_bone)
		var enabled: bool = pi < part_enabled.size() and bool(part_enabled[pi])
		var sim_pts: PackedVector3Array = part_sim_pts[pi] if pi < part_sim_pts.size() else PackedVector3Array()
		if not enabled or sim_pts.is_empty():
			var anchor_xf: Transform3D = body_skin[anchor_b] if anchor_b < body_skin.size() else Transform3D.IDENTITY
			for b_i in n_local:
				palette[int(pd.base) + b_i] = anchor_xf
			continue

		var cluster_map: RefCounted = pd.cluster_map
		var positions: PackedVector3Array = cluster_map.cluster_positions(sim_pts)
		if positions.size() != n_local:
			continue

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
		cluster_map.apply_clusters(palette, sim_pts, positions, max_ang_deg)

	return palette

static func _patch_centroid(pts: PackedVector3Array, ids: PackedInt32Array, ws: PackedFloat32Array) -> Vector3:
	var acc := Vector3.ZERO
	for i in ids.size():
		var vi := ids[i]
		if vi >= 0 and vi < pts.size():
			acc += pts[vi] * ws[i]
	return acc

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
